"""Explicitly allowlisted, deterministic, read-only tools for agent workflows."""

import json
import re
from dataclasses import dataclass
from typing import Callable

from usage.estimator import estimate_tokens

MAX_TOOL_INPUT = 8000


@dataclass(frozen=True)
class ToolSpec:
    name: str
    description: str
    fn: Callable[[str], dict]


def _analyze_code_metrics(text: str) -> dict:
    lines = text.splitlines()
    non_empty = [ln for ln in lines if ln.strip()]
    todos = sum(1 for ln in lines if "TODO" in ln.upper() or "FIXME" in ln.upper())
    max_len = max((len(ln) for ln in lines), default=0)
    return {
        "total_lines": len(lines),
        "non_empty_lines": len(non_empty),
        "todo_or_fixme_count": todos,
        "max_line_length": max_len,
        "estimated_tokens": estimate_tokens(text),
    }


def _extract_symbols(text: str) -> dict:
    defs = re.findall(r"^\s*(?:async\s+)?def\s+([A-Za-z_][A-Za-z0-9_]*)", text, re.M)
    classes = re.findall(r"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)", text, re.M)
    js_funcs = re.findall(r"\bfunction\s+([A-Za-z_][A-Za-z0-9_]*)", text)
    return {
        "functions": defs[:25],
        "classes": classes[:25],
        "js_functions": js_funcs[:25],
    }


def _validate_json_payload(text: str) -> dict:
    try:
        parsed = json.loads(text)
        if isinstance(parsed, dict):
            return {"valid_json": True, "type": "object", "keys": list(parsed.keys())[:20]}
        if isinstance(parsed, list):
            return {"valid_json": True, "type": "array", "length": len(parsed)}
        return {"valid_json": True, "type": type(parsed).__name__}
    except ValueError:
        return {"valid_json": False}


def _build_review_checklist(text: str) -> dict:
    items = [
        "Verify input validation and boundary limits",
        "Check error handling and safe failure paths",
        "Confirm no credentials or sensitive data are exposed",
    ]
    if "async" in text.lower() or "await" in text.lower():
        items.append("Verify cancellation, timeout, and concurrency safety")
    if "sql" in text.lower() or "db" in text.lower():
        items.append("Verify parameterized queries and transaction boundaries")
    return {"checklist": items}


class ToolRegistry:
    """Validates tool names and inputs against a strict allowlist."""

    def __init__(self):
        self._tools: dict[str, ToolSpec] = {
            "analyze_code_metrics": ToolSpec(
                name="analyze_code_metrics",
                description="Computes line counts, TODO/FIXME markers, and estimated tokens.",
                fn=_analyze_code_metrics,
            ),
            "extract_symbols": ToolSpec(
                name="extract_symbols",
                description="Extracts class and function symbol names from source text.",
                fn=_extract_symbols,
            ),
            "validate_json_payload": ToolSpec(
                name="validate_json_payload",
                description="Checks whether provided text is valid JSON and summarizes its shape.",
                fn=_validate_json_payload,
            ),
            "build_review_checklist": ToolSpec(
                name="build_review_checklist",
                description="Generates a targeted engineering review checklist from the goal.",
                fn=_build_review_checklist,
            ),
        }

    def list_tools(self) -> list[dict[str, str]]:
        return [{"name": t.name, "description": t.description} for t in self._tools.values()]

    def execute(self, name: str, raw_input: str) -> dict:
        if name not in self._tools:
            raise ValueError(f"Tool '{name}' is not in the permitted tool allowlist")
        if not isinstance(raw_input, str) or len(raw_input) > MAX_TOOL_INPUT:
            raise ValueError(f"Tool input must be a string <= {MAX_TOOL_INPUT} characters")
        return self._tools[name].fn(raw_input)
