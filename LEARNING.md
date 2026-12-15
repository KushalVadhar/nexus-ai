# Trace one run

1. Read `example()` in `apps/api/studio/graph.py`. Sketch the input and output of each node before running it.
2. In Workflow Studio, send two identical TODO lines. Inspect the optimizer's recorded input and output. One line was removed. Token savings require a tokenizer or provider accounting.
3. Inspect the prompt node. Its template adds instructions, so a shorter preceding output need not imply a shorter final prompt.
4. Make the validator require an absent string and run again. Compare the validator's failed event with the final node's skipped event. A downstream dependency can explain a missing output without a second exception.
5. Open the earlier run, move the cursor back, then forward again. Follow `StudioController.statuses` to see how filtering and folding recorded transitions reconstructs the view.

## Token reservation and reconciliation

1. Read `reserve_budget()` and `reconcile()` in `apps/api/usage/storage.py`.
2. Before calling an AI provider, the backend reserves `estimated_input_tokens + max_output_tokens` inside an immediate SQLite transaction (`BEGIN IMMEDIATE`). This prevents concurrent requests from racing past the daily token budget.
3. After the provider responds, `reconcile()` marks the reservation `reconciled` and records the actual provider-reported tokens (or clearly labeled `estimated` / `simulated` tokens when provider metadata is absent). On failure or cancellation, the reservation is released so unused budget is returned.
4. Read `TokenOptimizer.optimize()` in `apps/api/optimizer/engine.py` to see how whitespace normalization, history deduplication, and context-window trimming reduce input tokens while preserving the latest user turn.

## Bounded agentic execution

1. Read `apps/api/agent/tools.py` and `apps/api/agent/runner.py`.
2. Tools are strictly allowlisted, read-only functions (`analyze_code_metrics`, `extract_symbols`, `validate_json_payload`, `build_review_checklist`) with no shell or filesystem access.
3. Every run enforces `max_steps`, `max_tokens`, `timeout_seconds`, and an optional `asyncio.Event` human-approval gate before calling the AI provider.

Delete the edge into the prompt node and validate. The editor permits an intermediate disconnected state so rewiring takes two gestures. The server rejects publication. Reconnect the ports and validate again. Move several selected nodes with one drag, then undo once. Only the final positions were added to history.
