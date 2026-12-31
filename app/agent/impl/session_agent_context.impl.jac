impl session_context_snapshot -> AgentContext {
    return AgentContext(
        cwd=plugins.cwd or "",
        session_id=plugins.session_id,
        model=get_model_state(),
        thinking=get_thinking_level_state(),
        active_cancel=plugins.active_cancel,
        registry=plugins.reg,
    );
}

impl session_agent_context -> AgentContext {
    return AgentContext(source=session_context_snapshot);
}
