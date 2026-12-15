"""Pydantic models for token usage, budgets, optimization metrics, and analytics."""

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field


class StrictUsageModel(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class TokenUsage(StrictUsageModel):
    input_tokens: int = Field(ge=0)
    output_tokens: int = Field(ge=0)
    total_tokens: int = Field(ge=0)
    is_estimated: bool
    accounting_source: Literal["provider", "estimated", "simulated"]
    provider: str
    model: str


class OptimizationMetrics(StrictUsageModel):
    original_input_tokens: int = Field(ge=0)
    optimized_input_tokens: int = Field(ge=0)
    tokens_saved: int = Field(ge=0)
    reduction_pct: float = Field(ge=0.0, le=100.0)
    latency_ms: float = Field(ge=0.0)
    applied_techniques: list[str] = Field(default_factory=list)


class BudgetConfig(StrictUsageModel):
    daily_token_budget: int = Field(default=100000, ge=100, le=100_000_000)
    warning_threshold_pct: float = Field(default=80.0, ge=1.0, le=100.0)
    requests_per_minute: int = Field(default=30, ge=1, le=10000)
    requests_per_day: int = Field(default=500, ge=1, le=1_000_000)
    max_concurrent_requests: int = Field(default=4, ge=1, le=100)
    max_input_chars: int = Field(default=32000, ge=100, le=200_000)
    max_output_tokens: int = Field(default=800, ge=1, le=32000)
    duplicate_window_seconds: float = Field(default=2.0, ge=0.0, le=60.0)


class BudgetUpdate(StrictUsageModel):
    daily_token_budget: int | None = Field(default=None, ge=100, le=100_000_000)
    warning_threshold_pct: float | None = Field(default=None, ge=1.0, le=100.0)
    requests_per_minute: int | None = Field(default=None, ge=1, le=10000)
    requests_per_day: int | None = Field(default=None, ge=1, le=1_000_000)


class BudgetStatus(StrictUsageModel):
    daily_token_budget: int
    tokens_consumed_today: int
    tokens_reserved_today: int
    tokens_remaining: int
    percentage_consumed: float
    warning_threshold_pct: float
    warning_triggered: bool
    budget_exceeded: bool
    requests_today: int
    requests_per_day_limit: int
    requests_per_minute_limit: int
    next_reset_at: str
    seconds_until_reset: int
    budget_scope: Literal["application"] = "application"


class DailyUsagePoint(StrictUsageModel):
    day: str
    requests: int
    successful_requests: int
    failed_requests: int
    input_tokens: int
    output_tokens: int
    total_tokens: int
    tokens_saved: int


class BreakdownItem(StrictUsageModel):
    key: str
    requests: int
    total_tokens: int
    input_tokens: int
    output_tokens: int
    tokens_saved: int


class UsageSummary(StrictUsageModel):
    range: Literal["today", "7d", "30d"]
    total_requests: int
    successful_requests: int
    failed_requests: int
    total_tokens: int
    input_tokens: int
    output_tokens: int
    provider_measured_tokens: int
    estimated_tokens: int
    simulated_tokens: int
    total_tokens_saved: int
    avg_latency_ms: float
    estimated_cost_usd: float | None = None
    budget: BudgetStatus
    daily_series: list[DailyUsagePoint]
    by_workflow: list[BreakdownItem]
    by_provider: list[BreakdownItem]
