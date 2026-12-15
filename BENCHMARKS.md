# Local simulation measurements

On Windows AMD64 with Python 3.14.0, ten consecutive runs of the six-node example produced 20 events per run. Median execution took **368.44 ms**, including the configured 120 ms simulated provider wait and SQLite writes. Reading the run, pinned graph and events from the same database took **16.62 ms** at the median.

Reproduce with `benchmark_studio.py` as described in [DEVELOPMENT](DEVELOPMENT.md). The harness uses a new temporary database and the same two-line input for each run. It measures wall time in-process. Browser rendering, network transfer, real inference latency and cost are outside these measurements.

## Editor widget measurements

Windows AMD64, Flutter debug widget-test runner, default 800 ? 600 logical viewport. The full test suite ran concurrently across test files. Each generated chain has positioned nodes and one edge between consecutive nodes. The timer covers widget mounting and, separately, eight alternating 48-pixel horizontal drags with a widget pump after each. Offscreen nodes are culled. Each row is from one run.

| Nodes | Initial mount (ms) | Median drag and pump (ms) |
|---:|---:|---:|
| 10 | 148.80 | 46.21 |
| 50 | 139.13 | 33.17 |
| 100 | 131.95 | 35.20 |

Run `flutter test test/editor_test.dart --reporter expanded` to regenerate the fixtures and measurements. These numbers include test dispatch and framework work. They do not establish GPU frame rates or a speedup as graphs grow.

## Token Optimization Benchmarks

Reproduce with `..\..\.venv\Scripts\python.exe benchmark_optimizer.py` from `apps/api`. All measurements below were recorded on Windows AMD64 using deterministic fixtures and `MockProvider`, comparing `unoptimized` against `fast`, `balanced`, and `deep` modes. `Keep` verifies that the final user instruction was preserved intact.

| Scenario | Mode | Input Tokens (Est.) | Saved (Est.) | Reduction % | Optimizer Overhead (ms) | Latest Preserved |
|---|---|---:|---:|---:|---:|---|
| short_conversation | unoptimized / fast / balanced / deep | 48 | 0 | 0.0% | 0.036–0.150 | True |
| long_conversation | unoptimized | 7341 | 0 | 0.0% | 0.000 | True |
| long_conversation | fast | 1765 | 5576 | 76.0% | 0.725 | True |
| long_conversation | balanced | 5826 | 1515 | 20.6% | 0.652 | True |
| long_conversation | deep | 7341 | 0 | 0.0% | 0.466 | True |
| coding_question | unoptimized | 218 | 0 | 0.0% | 0.000 | True |
| coding_question | fast | 50 | 168 | 77.1% | 0.065 | True |
| coding_question | balanced / deep | 182 | 36 | 16.5% | 0.038–0.042 | True |
| multi_step_task | unoptimized | 182 | 0 | 0.0% | 0.000 | True |
| multi_step_task | fast | 50 | 132 | 72.5% | 0.144 | True |
| multi_step_task | balanced / deep | 165 | 17 | 9.3% | 0.043–0.047 | True |
| technical_docs | unoptimized | 388 | 0 | 0.0% | 0.000 | True |
| technical_docs | fast | 47 | 341 | 87.9% | 0.069 | True |
| technical_docs | balanced / deep | 388 | 0 | 0.0% | 0.041–0.043 | True |

Limitations: Token counts are heuristic estimates (`ceil(chars/4)` + framing overhead) in mock mode; real provider BPE tokenization and upstream network latency are not included in this deterministic harness.

## Checkpoint trials on December 15, 2026

On Windows AMD64 and Python 3.14.0, ten six-node mock runs each produced 20 events. Each run was paired with a continuation after the reviewer and a second branch with an injected validator failure. Median wall times were 389.65 ms for a full run, 16.61 ms for a recorded read, 203.53 ms for continuation and 189.52 ms for the injected failure. The benchmark asserts that neither branch starts the reviewer and the failed branch skips the final report. Timings include local database work. The full run includes the 120 ms mock wait. Reproduce with `benchmark_studio.py` from apps/api.
