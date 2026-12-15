"""Version-one graph wire format and deterministic dependency ordering."""
from collections import deque
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

Identifier = Annotated[str, Field(pattern=r"^[A-Za-z][A-Za-z0-9_-]{0,47}$")]
ShortText = Annotated[str, Field(min_length=1, max_length=80)]


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class Position(StrictModel):
    x: float = Field(ge=-100000, le=100000)
    y: float = Field(ge=-100000, le=100000)


class Node(StrictModel):
    position: Position | None = None
    id: Identifier
    kind: Literal["input", "deduplicate", "prompt", "mock_llm", "llm", "condition", "transform", "validate", "output"]
    label: ShortText
    template: str | None = Field(default=None, max_length=1000)
    required_text: str | None = Field(default=None, max_length=100)

    @model_validator(mode="after")
    def check_config(self):
        if self.kind == "prompt":
            if self.template is None or self.template.count("{input}") != 1:
                raise ValueError("A prompt needs exactly one {input} placeholder")
        elif self.template is not None:
            raise ValueError("Only a prompt accepts a template")
        if self.kind in {"condition", "validate"}:
            if not self.required_text:
                raise ValueError("A condition or validator needs required_text")
        elif self.required_text is not None:
            raise ValueError("Only a condition or validator accepts required_text")
        return self


class Edge(StrictModel):
    source: Identifier
    target: Identifier
    outlet: Literal["out", "true", "false"] = "out"


class Graph(StrictModel):
    schema_version: Literal[1]
    name: ShortText
    nodes: list[Node] = Field(min_length=2, max_length=128)
    edges: list[Edge] = Field(min_length=1, max_length=256)

    def dependencies(self) -> dict[str, list[str]]:
        parents = {node.id: [] for node in self.nodes}
        for edge in self.edges:
            parents[edge.target].append(edge.source)
        return parents

    def order(self) -> list[str]:
        children = {node.id: [] for node in self.nodes}
        degree = dict.fromkeys(children, 0)
        for edge in self.edges:
            children[edge.source].append(edge.target)
            degree[edge.target] += 1
        ready = deque(key for key in children if degree[key] == 0)
        result = []
        while ready:
            key = ready.popleft()
            result.append(key)
            for child in children[key]:
                degree[child] -= 1
                if degree[child] == 0:
                    ready.append(child)
        if len(result) != len(children):
            raise ValueError("Graph contains a cycle")
        return result

    @model_validator(mode="after")
    def check_graph(self):
        kinds = {n.id: n.kind for n in self.nodes}
        if len(kinds) != len(self.nodes):
            raise ValueError("Duplicate node ID")
        if list(kinds.values()).count("input") != 1 or list(kinds.values()).count("output") != 1:
            raise ValueError("Graph needs one input and one final output")
        pairs = set()
        for edge in self.edges:
            pair = (edge.source, edge.target)
            if any(key not in kinds for key in pair):
                raise ValueError("Edge references an unknown node")
            if edge.outlet != "out" and kinds[edge.source] != "condition":
                raise ValueError("Only a condition has true and false ports")
            if pair in pairs:
                raise ValueError("Duplicate edge")
            pairs.add(pair)
        self.order()
        sources, targets = {a for a, _ in pairs}, {b for _, b in pairs}
        for key, kind in kinds.items():
            if (key not in targets) != (kind == "input") or (key not in sources) != (kind == "output"):
                raise ValueError("Every node must lie on a path from input to final output")
        return self


def example() -> Graph:
    nodes = [
        Node(id="source", kind="input", label="Code snippet"),
        Node(id="context", kind="deduplicate", label="Remove repeated lines"),
        Node(id="prompt", kind="prompt", label="Review instructions", template="Review this snippet:\n{input}"),
        Node(id="review", kind="mock_llm", label="Simulated reviewer"),
        Node(id="check", kind="validate", label="Validate report", required_text="Mock review"),
        Node(id="report", kind="output", label="Final report"),
    ]
    return Graph(schema_version=1, name="Code Review Agent", nodes=nodes,
                 edges=[Edge(source=a.id, target=b.id) for a, b in zip(nodes, nodes[1:])])
