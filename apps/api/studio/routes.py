import asyncio
import json
import os
import re
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, HTTPException, Query, Request, Response
from fastapi.responses import StreamingResponse
from pydantic import Field

from .graph import Graph, Identifier, StrictModel, example
from .engine import checkpoint

router = APIRouter(prefix="/studio", tags=["Workflow Studio"])


class RunRequest(StrictModel):
    workflow_id: UUID
    version: int = Field(ge=1)
    input: str = Field(min_length=1, max_length=8000)
    timeout_seconds: int = Field(default=10, ge=1, le=30)


def safe_for_storage(value: str):
    for name in ("OPENAI_API_KEY", "GEMINI_API_KEY"):
        key = os.getenv(name)
        if key and key in value:
            raise HTTPException(422, "Remove credentials before recording a trace")
    if re.search(r"(?:Bearer\s+\S{8,}|(?:api[_-]?key|password|secret)\s*[:=]\s*\S+|sk-[\w-]{16,}|AIza[\w-]{30,})", value, re.I):
        raise HTTPException(422, "Remove credential-like content before recording a trace")


def lookup(fn, *args):
    try:
        return fn(*args)
    except KeyError:
        raise HTTPException(404, "Record not found") from None


@router.get("/example")
def get_example() -> Graph:
    return example()


@router.post("/validate")
def validate(graph: Graph):
    safe_for_storage(graph.model_dump_json())
    return {"order": graph.order()}


@router.get("/workflows")
def workflows(request: Request):
    return request.app.state.engine.ledger.workflows()


@router.post("/workflows", status_code=201)
def create(graph: Graph, request: Request):
    safe_for_storage(graph.model_dump_json())
    return request.app.state.engine.ledger.save(graph)


@router.put("/workflows/{key}")
def revise(key: UUID, graph: Graph, base: Annotated[int, Query(ge=1)], request: Request):
    safe_for_storage(graph.model_dump_json())
    try:
        return lookup(request.app.state.engine.ledger.save, graph, key.hex, base)
    except ValueError as error:
        raise HTTPException(409, str(error)) from None


@router.delete("/workflows/{key}", status_code=204)
def archive_workflow(key: UUID, request: Request):
    lookup(request.app.state.engine.ledger.archive, key.hex)
    return Response(status_code=204)


@router.get("/workflows/{key}/{version}")
def get_version(key: UUID, version: int, request: Request):
    return lookup(request.app.state.engine.ledger.graph, key.hex, version)


@router.post("/runs", status_code=202)
async def start_run(body: RunRequest, request: Request):
    safe_for_storage(body.input)
    engine = request.app.state.engine
    graph = Graph.model_validate(lookup(engine.ledger.graph, body.workflow_id.hex, body.version))
    try:
        key = engine.start(body.workflow_id.hex, body.version, graph, body.input, body.timeout_seconds)
    except ValueError as error:
        raise HTTPException(429, str(error)) from None
    return {"id": key, "mode": "provider" if any(n.kind == "llm" for n in graph.nodes) else "simulation"}


class BranchRequest(StrictModel):
    node: Identifier
    replacement: str | None = Field(default=None, max_length=8000)
    fail_at: Identifier | None = None
    timeout_seconds: int = Field(default=10, ge=1, le=30)


@router.post("/runs/{key}/branches", status_code=202)
async def branch_run(key: UUID, body: BranchRequest, request: Request):
    engine = request.app.state.engine
    run = lookup(engine.ledger.run, key.hex)
    if run["status"] == "running":
        raise HTTPException(409, "Wait for the original run to finish")
    safe_for_storage(body.replacement or "")
    workflow, version = run["workflow_id"], run["version"]
    graph = Graph.model_validate(engine.ledger.graph(workflow, version))
    try:
        branch = checkpoint(engine.ledger, key.hex, graph, body.node, body.replacement, body.fail_at)
    except ValueError as error:
        raise HTTPException(422, str(error)) from None
    try:
        child = engine.start(workflow, version, graph, "", body.timeout_seconds, branch)
    except ValueError as error:
        raise HTTPException(429, str(error)) from None
    return {"id": child, "parent": key.hex, "mode": "continuation"}


@router.get("/runs")
def runs(request: Request):
    return request.app.state.engine.ledger.runs()


@router.get("/runs/{key}")
def recorded(key: UUID, request: Request):
    ledger = request.app.state.engine.ledger
    run = lookup(ledger.run, key.hex)
    events = ledger.events(key.hex)
    graph = ledger.graph(run["workflow_id"], run["version"])
    mode = events[0]["data"]["mode"] if events else "unknown"
    if mode == "simulation" and any(n["kind"] == "llm" for n in graph["nodes"]):
        mode = "provider"
    return {**run, "mode": mode, "graph": graph, "events": events}


@router.get("/runs/{key}/events")
async def events(key: UUID, request: Request, after: Annotated[int, Query(ge=0)] = 0):
    ledger = request.app.state.engine.ledger
    lookup(ledger.run, key.hex)

    async def stream():
        cursor = after
        while True:
            # Read status first so a concurrent terminal commit cannot hide its event.
            try:
                terminal = ledger.run(key.hex)["status"] != "running"
            except KeyError:
                return
            for event in ledger.events(key.hex, cursor):
                cursor = event["seq"]
                yield f"id: {cursor}\ndata: {json.dumps(event)}\n\n"
            if terminal or await request.is_disconnected():
                return
            await asyncio.sleep(.05)
    return StreamingResponse(stream(), media_type="text/event-stream", headers={"Cache-Control":"no-store"})


@router.post("/runs/{key}/cancel", status_code=202)
async def cancel(key: UUID, request: Request):
    engine = request.app.state.engine
    lookup(engine.ledger.run, key.hex)
    if key.hex in engine.active:
        engine.active[key.hex].stop.set()
    return {"id":key.hex}


@router.delete("/runs/{key}", status_code=204)
async def delete(key: UUID, request: Request):
    ledger = request.app.state.engine.ledger
    lookup(ledger.run, key.hex)
    try:
        ledger.delete(key.hex)
    except ValueError as error:
        raise HTTPException(409, str(error)) from None
    return Response(status_code=204)


@router.get("/compare/{left}/{right}")
def compare(left: UUID, right: UUID, request: Request):
    first, second = recorded(left, request), recorded(right, request)
    if first["workflow_id"] != second["workflow_id"]:
        raise HTTPException(422, "Select two runs of the same workflow")
    if "running" in (first["status"], second["status"]):
        raise HTTPException(409, "Wait for both runs to finish")

    def index(run):
        return {e["node"]: e for e in run["events"] if e["node"] is not None}

    a, b = index(first), index(second)
    labels = {n["id"]: n["label"] for run in (first, second) for n in run["graph"]["nodes"]}
    rows = []
    for node, label in labels.items():
        before, after = a.get(node, {}), b.get(node, {})
        old, new = before.get("data", {}), after.get("data", {})
        rows.append({"node": node, "label": label, "before": before.get("status", "absent"),
                     "after": after.get("status", "absent"), "old": old, "new": new,
                     "changed": before.get("status") != after.get("status") or
                     old.get("output") != new.get("output") or old.get("reason") != new.get("reason")})
    return {"rows": rows, "changed": sum(row["changed"] for row in rows)}
