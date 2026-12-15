"""Strict Pydantic schemas for controlled agent execution."""

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field


class StrictAgentModel(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class AgentRunRequest(StrictAgentModel):
    goal: str = Field(min_length=1, max_length=4000)
    code_context: str = Field(default="", max_length=8000)
    workflow: Literal["software_dev", "interview_prep", "research_analysis"] = "software_dev"
    max_steps: int = Field(default=5, ge=2, le=8)
    max_tokens: int = Field(default=4000, ge=200, le=16000)
    timeout_seconds: int = Field(default=20, ge=2, le=30)
    require_approval: bool = False


class AgentApprovalRequest(StrictAgentModel):
    approved: bool


class AgentStepRecord(StrictAgentModel):
    step_index: int
    stage: Literal["plan", "tool", "solution", "review"]
    title: str
    status: Literal[
        "pending",
        "running",
        "awaiting_approval",
        "completed",
        "failed",
        "cancelled",
        "skipped",
    ]
    tool_name: str | None = None
    input_summary: str = ""
    output_summary: str = ""
    tokens_used: int = 0
    duration_ms: float = 0.0


class AgentRunRecord(StrictAgentModel):
    id: str
    goal: str
    workflow: str = "software_dev"
    status: Literal["running", "awaiting_approval", "completed", "failed", "cancelled"]
    max_steps: int
    max_tokens: int
    tokens_used: int
    require_approval: bool
    created_at: str
    updated_at: str
    final_output: str | None = None
    error: str | None = None
    steps: list[AgentStepRecord] = Field(default_factory=list)
