# Workflow Studio

An engineer reviewing an agent pipeline needs to identify exactly where context changed or a check failed. The reproducible demonstration is a graph that receives a snippet, removes repeated lines, constructs a prompt, simulates a model response, validates it, and records the output.

Select any node after execution to compare its input with its output. Two versions of a validator can disagree on the same input. Execution History keeps the original evidence for each. The example's duplicate-line filter is deliberately visible because removing repeated source lines can change program meaning.

The Playground remains the entry point for free-form conversations. Studio live providers, token budgets, checkpoint branching and comparative evaluations are later milestones. See [implementation order](ROADMAP.md).

## Visual authoring

The desktop canvas supports creating disconnected drafts, connecting ports, moving selections, snapping, fit, reset, and minimap navigation. Inspectors and the palette switch to sheets on small screens. The JSON transformer pretty-prints valid JSON with sorted keys. Human approval is preview-only pending a durable approval lifecycle. The deterministic simulator exposes its fixed settings. Live model controls belong to Phase 3.
