"""Optional model pricing lookup from environment configuration (returns None if unconfigured)."""

import json
import os
from functools import lru_cache


@lru_cache(maxsize=4)
def _load_pricing_table(raw_json: str) -> dict[str, tuple[float, float]]:
    if not raw_json.strip():
        return {}
    try:
        parsed = json.loads(raw_json)
    except ValueError:
        return {}
    if not isinstance(parsed, dict):
        return {}
    table: dict[str, tuple[float, float]] = {}
    for model, rates in parsed.items():
        if not isinstance(model, str) or not isinstance(rates, dict):
            continue
        in_rate = rates.get("input_per_1m")
        out_rate = rates.get("output_per_1m")
        if isinstance(in_rate, (int, float)) and isinstance(out_rate, (int, float)):
            table[model] = (max(0.0, float(in_rate)), max(0.0, float(out_rate)))
    return table


def estimate_cost_usd(model: str, input_tokens: int, output_tokens: int) -> float | None:
    """Compute estimated USD cost only when NEXUS_MODEL_PRICING_JSON defines rates for `model`."""
    raw = os.getenv("NEXUS_MODEL_PRICING_JSON", "")
    table = _load_pricing_table(raw)
    rates = table.get(model)
    if rates is None:
        return None
    in_per_1m, out_per_1m = rates
    cost = (max(0, input_tokens) / 1_000_000.0) * in_per_1m + (
        max(0, output_tokens) / 1_000_000.0
    ) * out_per_1m
    return round(cost, 8)
