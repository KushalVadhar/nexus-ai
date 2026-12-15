"""Context-window management, extractive summarization, and safe prompt optimization."""

import math
import re
import time
from dataclasses import dataclass, field
from typing import Literal


def _estimate_tokens(text: str) -> int:
    if not text:
        return 0
    return max(1, math.ceil(len(text) / 4))


def _estimate_messages(messages: list[dict[str, str]]) -> int:
    total = 3
    for msg in messages:
        total += 4 + _estimate_tokens(msg.get("role", "")) + _estimate_tokens(msg.get("content", ""))
    return total


@dataclass(frozen=True)
class OptimizationConfig:
    mode: Literal["fast", "balanced", "deep"] = "balanced"
    max_input_tokens: int = 6000
    max_output_tokens: int = 800
    max_input_chars: int = 32000
    normalize_whitespace: bool = True
    deduplicate_history_turns: bool = True
    deduplicate_long_message_lines: bool = False
    summarize_discarded: bool = True
    preserve_recent_turns: int = 2

    @classmethod
    def for_mode(
        cls, mode: Literal["fast", "balanced", "deep"] = "balanced", *, max_input_chars: int = 32000
    ) -> "OptimizationConfig":
        if mode == "fast":
            return cls(
                mode="fast",
                max_input_tokens=2000,
                max_output_tokens=400,
                max_input_chars=min(max_input_chars, 12000),
                deduplicate_long_message_lines=True,
                preserve_recent_turns=1,
            )
        if mode == "deep":
            return cls(
                mode="deep",
                max_input_tokens=10000,
                max_output_tokens=1400,
                max_input_chars=max_input_chars,
                deduplicate_long_message_lines=False,
                preserve_recent_turns=4,
            )
        return cls(
            mode="balanced",
            max_input_tokens=6000,
            max_output_tokens=800,
            max_input_chars=max_input_chars,
            deduplicate_long_message_lines=False,
            preserve_recent_turns=2,
        )


@dataclass
class OptimizationResult:
    messages: list[dict[str, str]]
    original_input_tokens: int
    optimized_input_tokens: int
    tokens_saved: int
    reduction_pct: float
    latency_ms: float
    applied_techniques: list[str] = field(default_factory=list)
    discarded_messages: int = 0
    summarized_messages: int = 0


class TokenOptimizer:
    """Applies safe, measurable token-reduction passes to chat message lists."""

    def __init__(self, config: OptimizationConfig | None = None):
        self.config = config or OptimizationConfig()

    def optimize(
        self, messages: list[dict[str, str]], *, workflow: str | None = None
    ) -> OptimizationResult:
        started = time.perf_counter()
        original_tokens = _estimate_messages(messages)
        if not messages:
            return OptimizationResult(
                messages=[],
                original_input_tokens=0,
                optimized_input_tokens=0,
                tokens_saved=0,
                reduction_pct=0.0,
                latency_ms=0.0,
            )

        try:
            return self._run(messages, workflow=workflow, original_tokens=original_tokens, started=started)
        except Exception:
            # Safe fallback: return unmodified messages if optimization encounters unexpected input.
            latency_ms = round((time.perf_counter() - started) * 1000.0, 3)
            return OptimizationResult(
                messages=[{"role": m["role"], "content": m["content"]} for m in messages],
                original_input_tokens=original_tokens,
                optimized_input_tokens=original_tokens,
                tokens_saved=0,
                reduction_pct=0.0,
                latency_ms=latency_ms,
                applied_techniques=["safe_fallback"],
            )

    def _run(
        self,
        messages: list[dict[str, str]],
        *,
        workflow: str | None,
        original_tokens: int,
        started: float,
    ) -> OptimizationResult:
        applied: list[str] = []
        working = [{"role": m["role"], "content": m["content"]} for m in messages]

        # 1. Safe whitespace normalization.
        if self.config.normalize_whitespace:
            changed = False
            for msg in working:
                cleaned = self._normalize_text(msg["content"])
                if cleaned != msg["content"]:
                    msg["content"] = cleaned
                    changed = True
            if changed:
                applied.append("normalize_whitespace")

        # 2. Workflow-specific prompt tightening on older history turns (never alters latest user instruction).
        if workflow and len(working) > 1:
            changed = False
            for msg in working[:-1]:
                tightened = self._tighten_workflow_boilerplate(msg["content"])
                if tightened != msg["content"]:
                    msg["content"] = tightened
                    changed = True
            if changed:
                applied.append("workflow_prompt_compression")

        # 3. Optional line deduplication on long non-final messages.
        if self.config.deduplicate_long_message_lines and len(working) > 1:
            changed = False
            for msg in working[:-1]:
                if len(msg["content"]) > 400:
                    deduped = self._dedupe_lines(msg["content"])
                    if deduped != msg["content"]:
                        msg["content"] = deduped
                        changed = True
            if changed:
                applied.append("deduplicate_lines")

        # 4. Remove consecutive duplicate turns in older history.
        if self.config.deduplicate_history_turns and len(working) > 2:
            protected_start = max(0, len(working) - self.config.preserve_recent_turns)
            head = working[:protected_start]
            tail = working[protected_start:]
            deduped_head: list[dict[str, str]] = []
            for msg in head:
                if (
                    deduped_head
                    and deduped_head[-1]["role"] == msg["role"]
                    and deduped_head[-1]["content"] == msg["content"]
                ):
                    continue
                deduped_head.append(msg)
            if len(deduped_head) < len(head):
                applied.append("deduplicate_history_turns")
                working = deduped_head + tail

        # 5. Token-aware context-window trimming with extractive summary of discarded turns.
        discarded_turns: list[dict[str, str]] = []
        summarized_count = 0
        if len(working) > 1 and (
            _estimate_messages(working) > self.config.max_input_tokens
            or sum(len(m["content"]) for m in working) > self.config.max_input_chars
        ):
            latest = working[-1]
            kept_reversed: list[dict[str, str]] = [latest]
            running_tokens = 3 + 4 + _estimate_tokens(latest["role"]) + _estimate_tokens(latest["content"])
            running_chars = len(latest["content"])
            summary_budget_tokens = 96 if self.config.summarize_discarded else 0

            for msg in reversed(working[:-1]):
                msg_tokens = 4 + _estimate_tokens(msg["role"]) + _estimate_tokens(msg["content"])
                msg_chars = len(msg["content"])
                if (
                    running_tokens + msg_tokens + summary_budget_tokens <= self.config.max_input_tokens
                    and running_chars + msg_chars <= self.config.max_input_chars
                ):
                    kept_reversed.append(msg)
                    running_tokens += msg_tokens
                    running_chars += msg_chars
                else:
                    discarded_turns.append(msg)

            working = list(reversed(kept_reversed))
            if discarded_turns:
                applied.append("context_window_trim")
                if self.config.summarize_discarded:
                    summary_msg = self._summarize_discarded(list(reversed(discarded_turns)))
                    if summary_msg is not None:
                        working.insert(0, summary_msg)
                        summarized_count = len(discarded_turns)
                        applied.append("extractive_history_summary")

        optimized_tokens = _estimate_messages(working)
        saved = max(0, original_tokens - optimized_tokens)
        reduction = round((saved / original_tokens) * 100.0, 2) if original_tokens > 0 else 0.0
        latency_ms = round((time.perf_counter() - started) * 1000.0, 3)

        return OptimizationResult(
            messages=working,
            original_input_tokens=original_tokens,
            optimized_input_tokens=optimized_tokens,
            tokens_saved=saved,
            reduction_pct=reduction,
            latency_ms=latency_ms,
            applied_techniques=applied,
            discarded_messages=len(discarded_turns),
            summarized_messages=summarized_count,
        )

    @staticmethod
    def _normalize_text(text: str) -> str:
        lines = [line.rstrip() for line in text.strip().splitlines()]
        return re.sub(r"\n{3,}", "\n\n", "\n".join(lines))

    @staticmethod
    def _tighten_workflow_boilerplate(text: str) -> str:
        # Remove repeated horizontal dividers or redundant blank padding in older workflow turns.
        return re.sub(r"[-=]{5,}", "---", text)

    @staticmethod
    def _dedupe_lines(text: str) -> str:
        seen: set[str] = set()
        out: list[str] = []
        for line in text.splitlines():
            stripped = line.strip()
            if stripped and stripped in seen:
                continue
            if stripped:
                seen.add(stripped)
            out.append(line)
        return "\n".join(out)

    @staticmethod
    def _summarize_discarded(discarded: list[dict[str, str]]) -> dict[str, str] | None:
        snippets: list[str] = []
        for msg in discarded[:4]:
            first_line = next((ln.strip() for ln in msg["content"].splitlines() if ln.strip()), "")
            if first_line:
                snippets.append(f"{msg['role']}: {first_line[:70]}")
        if not snippets:
            return None
        extra = f" (+{len(discarded) - len(snippets)} more)" if len(discarded) > len(snippets) else ""
        return {
            "role": "user",
            "content": f"[Earlier context summary{extra}: " + " | ".join(snippets) + "]",
        }
