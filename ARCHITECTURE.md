# Architecture

```mermaid
flowchart LR
  F[Flutter Workflow Studio] -->|save graph or start run| A[FastAPI Studio router]
  A --> G[Graph validation and topological order]
  A --> E[Async simulation engine]
  E -->|append transition| S[(SQLite)]
  A -->|version and history queries| S
  S -->|ordered events via FastAPI SSE| F
  P[Agent Playground] --> C[Existing chat router and provider adapters]
  C --> O[TokenOptimizer]
  C --> G2[RequestGuard & UsageLedger]
  G2 --> U[(SQLite usage.sqlite3)]
  D[Flutter Usage Analytics] -->|GET/PUT /usage/*| G2
  AG[Flutter Coding Agent] -->|POST/GET /agent/*| AR[AgentRunner & Allowlisted Tools]
  AR --> G2
  AR --> AS[(SQLite agent.sqlite3)]
```

## Graph contract

Schema version 1 accepts eight executable node kinds. Node IDs are stable across edits. Edge direction defines dependencies. A queue of nodes with zero remaining dependencies supplies a deterministic topological order in O(V + E) time and space. A cycle leaves nodes unvisited. The single source and sink checks ensure each node lies on an input-to-output path. At a join, the engine concatenates parent outputs in the graph's declared incoming-edge order.

## Execution and recovery

Each run references an immutable workflow revision. A transaction checks the editor's base revision before appending a new one. SQLite serializes writers. Each run has its own task and cancellation signal. Nodes execute sequentially within a run. Up to four runs may be active in one server worker. The 120 ms simulated provider wait yields to other tasks. Short SQLite operations are synchronous, so slow storage adds latency across runs.

The ledger appends node transitions, UTC timestamps and payloads. A run-level terminal event and its status update share a transaction. Startup closes unfinished nodes and marks an interrupted run failed. Replay loads the saved graph with its recorded events. Moving the Flutter cursor folds the event prefix into a node-status map in O(number of visible events). No model is needed to inspect yesterday's run.

SQLite gives durable history without installing a database service. An in-memory store loses evidence on restart. A distributed queue would require durable worker ownership and cancellation across processes. This release assumes one local worker. The separate chat endpoints retain their existing device-local conversation storage.

## Visual editor

The controller owns graph documents, selection and 40 undo snapshots. A pointer gesture keeps transient positions inside the canvas and commits its final positions as one edit. Snapshotting takes O(document size) per edit and avoids a separate inverse operation for each command.

Node widgets supply gestures, labels and ports. CustomPainter draws the dotted background and cubic connections behind them. Screen coordinates equal world coordinates multiplied by zoom, plus pan. Inverting that transform maps a pointer back to a port. Zooming at the pointer holds its world coordinate fixed. Offscreen cards are culled. Visible cards reuse widget instances while their position, appearance and status stay unchanged. Connections are repainted as a layer.

The client searches downstream from a proposed target using iterative DFS. Reaching the source would close a cycle. Hierarchical layout uses a topological pass, assigns each node one level beyond its deepest parent, and puts sibling nodes into separate columns. Both operations take O(V + E) time and space. Saving, importing and running still require backend graph validation.

Optional position and outlet fields extend v1. Legacy documents use a vertical fallback and unconditional edges. A condition can route its Boolean text to true and false outlets. Steps on inactive paths receive recorded skipped events. A join consumes active parents in edge order. Dependency failures still prevent execution. The client resumes an interrupted event subscription from the last sequence number and drops duplicates.

## Checkpoint continuation

POST `/studio/runs/{id}/branches` reads a terminal execution and its immutable revision. The engine indexes recorded outcomes and restores the topological prefix through the selected completed node. Inactive conditional paths remain inactive. An optional replacement changes only the checkpoint output in a new run. The first event records the parent ID, checkpoint, override flag and optional downstream failure target. Reused outputs carry no new provider usage or duration. The remaining steps run with the normal cancellation, capacity, deadline and dependency checks. The API rejects a remaining live model node even on a potentially inactive path.

GET `/studio/compare/{left}/{right}` matches terminal results by stable node ID within one workflow. It returns both payloads and marks status, output or failure reason differences. Comparing two recordings takes linear time in their events and payload sizes. Historical records support continuation using their original graph and the currently installed deterministic handlers.
