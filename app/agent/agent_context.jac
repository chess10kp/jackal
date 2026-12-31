"""Explicit agent tool context: cwd, session, model, thinking, cancellation."""

import os;

obj AgentContext {
    has cwd: str = "",
        session_id: str = "",
        model: str = "",
        thinking: any = None,
        active_cancel: any = None,
        registry: ToolRegistry | None = None,
        source: any = None;
}

def resolve_context(ctx: AgentContext) -> AgentContext;
def context_cwd(ctx: AgentContext) -> str;
def context_owner(ctx: AgentContext) -> str;
