import asyncio
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import httpx
from pydantic import ValidationError

from main import app
from studio.engine import Engine
from studio.graph import Edge, Graph, example
from studio.storage import Ledger


class GraphTests(unittest.TestCase):
    def test_roundtrip_order_and_invalid_graphs(self):
        graph = example()
        clone = Graph.model_validate_json(graph.model_dump_json())
        self.assertEqual(clone.order(), [n.id for n in graph.nodes])
        for edge in [Edge(source="report", target="source"),
                     Edge(source="unknown", target="prompt"), graph.edges[0]]:
            with self.subTest(edge=edge), self.assertRaises(ValidationError):
                Graph(**{**graph.model_dump(), "edges": [*graph.edges, edge]})
        with self.assertRaises(ValidationError):
            Graph(**{**graph.model_dump(), "edges": graph.edges[1:]})


class StudioTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "state.db"
        self.engine = Engine(Ledger(self.path))
        app.state.engine = self.engine
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
        self.addAsyncCleanup(self.client.aclose)
        self.addAsyncCleanup(self.engine.close)

    async def save(self, graph):
        response = await self.client.post("/studio/workflows", json=graph)
        self.assertEqual(response.status_code, 201, response.text)
        return response.json()["id"]

    async def test_validate_draft_and_execute_condition(self):
        graph = example().model_dump()
        graph["nodes"][-2]["kind"] = "condition"
        preview = await self.client.post("/studio/validate", json=graph)
        self.assertEqual(preview.status_code, 200)
        self.assertEqual(preview.json()["order"][-2:], ["check", "report"])
        self.assertEqual(self.engine.ledger.workflows(), [])
        for keyword, expected in [("Mock review", "true"), ("missing", "false")]:
            graph["nodes"][-2]["required_text"] = keyword
            run = await self.execute(await self.save(graph))
            output = next(e for e in run["events"] if e["node"] == "report" and e["status"] == "completed")
            self.assertEqual(output["data"]["output"], expected)
        graph["edges"].append({"source": "report", "target": "source"})
        self.assertEqual((await self.client.post("/studio/validate", json=graph)).status_code, 422)

    async def test_canvas_roundtrip_branch_join_and_archival(self):
        graph = {"schema_version": 1, "name": "Branch check", "nodes": [
            {"id": "src", "kind": "input", "label": "Source", "position": {"x": -32, "y": 512}},
            {"id": "gate", "kind": "condition", "label": "Contains TODO", "required_text": "TODO"},
            {"id": "yes", "kind": "transform", "label": "Format"},
            {"id": "no", "kind": "prompt", "label": "Other", "template": "Other {input}"},
            {"id": "end", "kind": "output", "label": "Result"}],
            "edges": [{"source": a, "target": b, "outlet": port} for a,b,port in [
                ("src","gate","out"),("gate","yes","true"),("gate","no","false"),
                ("yes","end","out"),("no","end","out")]]}
        key = await self.save(graph)
        saved = (await self.client.get(f"/studio/workflows/{key}/1")).json()
        self.assertEqual(saved["nodes"][0]["position"], graph["nodes"][0]["position"])
        imported = await self.save(saved)
        run = await self.execute(imported)
        self.assertEqual(run["status"], "completed")
        self.assertTrue(any(e["node"]=="no" and e["status"]=="skipped" for e in run["events"]))
        self.assertTrue(any(e["node"]=="end" and e["data"].get("output")=="true" for e in run["events"]))
        self.assertEqual((await self.client.delete(f"/studio/workflows/{imported}")).status_code,204)
        self.assertEqual([r["id"] for r in self.engine.ledger.workflows()], [key])
        self.assertEqual((await self.client.get("/studio/runs/"+run["id"])).json(),run)
        self.assertTrue(self.engine.ledger.workflows()[0]["created"])
        graph["edges"][0]["outlet"]="true"
        self.assertEqual((await self.client.post("/studio/validate",json=graph)).status_code,422)

    async def test_branch_reuses_prefix_and_compares_failure(self):
        graph = example().model_dump()
        key = await self.save(graph)
        original = await self.execute(key)
        url = f"/studio/runs/{original['id']}/branches"
        graph["name"] = "Newer revision"
        await self.client.put(f"/studio/workflows/{key}?base=1", json=graph)
        for options, expected in [({}, "completed"), ({"replacement": "Mock review revised"}, "completed"),
                                  ({"fail_at": "check"}, "failed")]:
            result = await self.client.post(url, json={"node": "review", **options})
            self.assertEqual(result.status_code, 202, result.text)
            child = result.json()["id"]
            await self.engine.active[child].task
            run = (await self.client.get(f"/studio/runs/{child}")).json()
            self.assertEqual(run["version"], 1)
            self.assertEqual(run["events"][0]["data"]["parent"], original["id"])
            self.assertFalse(any(e["node"] == "review" and e["status"] == "running" for e in run["events"]))
            self.assertEqual(run["status"], expected)
            comparison = (await self.client.get(f"/studio/compare/{original['id']}/{child}")).json()
            self.assertEqual(comparison["changed"], 3 if "replacement" in options else 2 if options else 0)
        self.assertEqual((await self.client.get("/studio/runs/"+original["id"])).json(), original)
        for body in [{"node":"report"}, {"node":"missing"}, {"node":"review","fail_at":"prompt"},
                     {"node":"review","replacement":"password=private"}]:
            self.assertEqual((await self.client.post(url,json=body)).status_code,422)

    async def test_live_suffix_is_blocked_before_provider_dispatch(self):
        graph = example().model_dump()
        graph["nodes"][3]["kind"] = "llm"
        key = await self.save(graph)
        run = self.engine.ledger.start(key, 1)
        self.engine.ledger.event(run,"source","completed",{"output":"sample"})
        self.engine.ledger.event(run,None,"failed",{})
        result = await self.client.post(f"/studio/runs/{run}/branches",json={"node":"source"})
        self.assertEqual(result.status_code,422)
        self.assertIn("live model",result.json()["detail"])
        self.assertEqual(len(self.engine.ledger.runs()),1)

    async def test_recovery_closes_unfinished_nodes_once(self):
        ledger = self.engine.ledger
        workflow = await self.save(example().model_dump())
        run = ledger.start(workflow, 1)
        ledger.event(run, "source", "completed", {"output": "sample"})
        ledger.event(run, "context", "running", {"input": "sample"})
        reopened = Ledger(self.path)
        events = reopened.events(run)
        states = {e["node"]: e["status"] for e in events}
        self.assertEqual(states, {"source": "completed", "context": "failed", "prompt": "skipped",
                                  "review": "skipped", "check": "skipped", "report": "skipped", None: "failed"})
        self.assertEqual(Ledger(self.path).events(run), events)

    async def execute(self, key, version=1):
        response = await self.client.post("/studio/runs", json={"workflow_id":key, "version":version,
                                               "input":"TODO add retry\nTODO add retry"})
        self.assertEqual(response.status_code,202)
        rid = response.json()["id"]
        await self.engine.active[rid].task
        return (await self.client.get(f"/studio/runs/{rid}")).json()

    async def test_versions_failure_replay_and_deletion(self):
        graph = example().model_dump()
        key = await self.save(graph)
        first = await self.execute(key)
        self.assertEqual(first["status"], "completed")
        completed = {e["node"]:e["data"] for e in first["events"] if e["node"] and e["status"]=="completed"}
        self.assertEqual(completed["context"]["removed_lines"],1)
        self.assertIn("1 TODO",completed["report"]["output"])
        graph["nodes"][-2]["required_text"]="missing"
        url=f"/studio/workflows/{key}?base=1"
        self.assertEqual((await self.client.put(url,json=graph)).status_code,200)
        self.assertEqual((await self.client.put(url,json=graph)).status_code,409)
        second = await self.execute(key,2)
        self.assertEqual(second["status"], "failed")
        self.assertIn(("report","skipped"),[(e["node"],e["status"]) for e in second["events"]])
        app.state.engine=Engine(Ledger(self.path))
        with patch("studio.engine.evaluate",side_effect=AssertionError("Replay executed a node")):
            replay=(await self.client.get("/studio/runs/"+first["id"])).json()
            self.assertEqual(replay,first)
            stream=await self.client.get(f"/studio/runs/{first['id']}/events",params={"after":first["events"][-2]["seq"]})
            self.assertEqual(stream.text.count("data: "),1)
        self.assertEqual((await self.client.delete("/studio/runs/"+second["id"])).status_code,204)
        self.assertEqual((await self.client.get("/studio/runs/"+second["id"])).status_code,404)

    async def test_cancel_limits_and_privacy(self):
        key = await self.save(example().model_dump())
        req={"workflow_id":key,"version":1,"input":"safe"}
        jobs=[]
        for _ in range(4):
            response=await self.client.post("/studio/runs", json=req)
            jobs.append(response.json()["id"])
        self.assertEqual((await self.client.post("/studio/runs",json=req)).status_code,429)
        tasks=[self.engine.active[k].task for k in jobs]
        for k in jobs:
            await self.client.post(f"/studio/runs/{k}/cancel")
        await asyncio.gather(*tasks)
        for k in jobs:
            events=self.engine.ledger.events(k)
            self.assertEqual(events[-1]["status"],"cancelled")
            self.assertEqual(len({e["seq"] for e in events}),len(events))
        self.assertEqual((await self.client.post("/studio/runs", json={**req,"input":"password=private"})).status_code,422)
