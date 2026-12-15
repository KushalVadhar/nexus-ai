"""Run from apps/api. Uses an isolated temporary database and no credentials."""
import asyncio
import platform
import statistics
import tempfile
import time
from pathlib import Path

from studio.engine import Engine, checkpoint
from studio.graph import example
from studio.storage import Ledger


async def benchmark():
    graph = example()
    with tempfile.TemporaryDirectory() as directory:
        ledger = Ledger(Path(directory) / "bench.db")
        version = ledger.save(graph)
        engine = Engine(ledger)
        runs, reads = [], []
        continuations, failures = [], []
        for _ in range(10):
            start = time.perf_counter()
            key = engine.start(version["id"], 1, graph, "TODO review\nTODO review", 10)
            await engine.active[key].task
            runs.append((time.perf_counter() - start) * 1000)
            start = time.perf_counter()
            record = ledger.run(key)
            ledger.graph(record["workflow_id"], record["version"])
            events = ledger.events(key)
            reads.append((time.perf_counter() - start) * 1000)
            assert events[-1]["status"] == "completed"
            for failure, samples in [(None, continuations), ("check", failures)]:
                start = time.perf_counter()
                branch = checkpoint(ledger, key, graph, "review", None, failure)
                child = engine.start(version["id"], 1, graph, "", 10, branch)
                await engine.active[child].task
                samples.append((time.perf_counter() - start) * 1000)
                trace = ledger.events(child)
                assert trace[-1]["status"] == ("failed" if failure else "completed")
                assert not any(e["node"] == "review" and e["status"] == "running" for e in trace)
                if failure:
                    assert any(e["node"] == "report" and e["status"] == "skipped" for e in trace)
        print(platform.system(), platform.machine(), platform.python_version())
        print(f"10 runs, {len(events)} events/run, median execution {statistics.median(runs):.2f} ms,"
              f" median recorded read {statistics.median(reads):.2f} ms")
        print(f"Median continuation {statistics.median(continuations):.2f} ms,"
              f" median injected validation failure {statistics.median(failures):.2f} ms")


if __name__ == "__main__":
    asyncio.run(benchmark())
