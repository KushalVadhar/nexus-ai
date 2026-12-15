"""Deterministic token estimation helpers (clearly labeled as estimates, never exact)."""

import math


def estimate_tokens(text: str) -> int:
    """Approximate token count using ~4 chars/token heuristic when provider usage is unavailable."""
    if not text:
        return 0
    return max(1, math.ceil(len(text) / 4))


def estimate_messages_tokens(messages: list[dict[str, str]]) -> int:
    """Estimate input tokens for a chat message list including per-message framing overhead."""
    total = 3  # conversation priming overhead
    for msg in messages:
        total += 4  # role + message framing
        total += estimate_tokens(msg.get("role", ""))
        total += estimate_tokens(msg.get("content", ""))
    return total
