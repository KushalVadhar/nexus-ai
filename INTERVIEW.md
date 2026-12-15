# Engineering interview notes

**Why store workflow versions?** Node IDs can stay the same while templates or edges change. Pinning the version lets a reviewer inspect the exact instructions and dependencies used by a run.

**What happens if two editors save concurrently?** Each update sends its base version. An immediate SQLite transaction compares it with the latest version and returns a conflict to the stale writer. The editor can reload before making another revision.

**What makes replay deterministic?** A recorded replay reads persisted transitions and outputs. Even if a future provider changes, stepping through an existing record requires no inference. Running a new simulation creates a separate run with new timestamps.

**What would you change for multiple workers?** Move run ownership and cancellation signals out of process, replace unconditional startup recovery with leased ownership, and isolate tenant data. Otherwise starting one worker could mark another worker's active run failed.

**How would you enforce a token budget?** Before a live call, atomically reserve enough allowance for the input and permitted output. Reconcile against provider-reported usage on completion. A lost response needs explicit unknown-usage handling. Studio currently simulates the model and records no billable token measurements.

**How does zoom avoid shifting the node under the mouse?** Convert the pointer to world coordinates using the original transform, change scale, then solve for the new pan that maps that world coordinate back to the same pointer.

**Why validate a connection twice?** Client DFS gives immediate cycle feedback while an edge is being edited. A caller can bypass Flutter, so FastAPI validates the entire document independently before storing or executing it.

**How is an untaken branch different from a failure?** The engine tracks nodes skipped because their input route was inactive. A join omits those inputs. A failed active dependency causes a downstream skip and a failed run.

**How do you prevent concurrent requests from overshooting a daily token budget?** Using atomic `BEGIN IMMEDIATE` reservations in SQLite (`UsageLedger.reserve_budget`) before calling the provider, then reconciling against provider-reported usage (`reconcile`) or releasing on failure.

**How do you distinguish measured vs estimated token usage?** `ProviderUsage` and `usage_events` store `is_estimated` and `accounting_source` (`provider`, `estimated`, or `simulated`) so analytics never present heuristic character estimates as exact provider billing.

**How do you make an AI agent safe in production?** Enforce an explicit read-only tool allowlist (`ToolRegistry`), validate tool inputs, cap `max_steps`, `max_tokens`, and `timeout_seconds`, reserve tokens atomically in `UsageLedger`, and support cancellation plus a human-approval gate (`awaiting_approval`).
