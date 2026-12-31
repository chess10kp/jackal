impl resolve_context(ctx: AgentContext) -> AgentContext {
    if ctx.source is None {
        return ctx;
    }
    return ctx.source();
}

impl context_cwd(ctx: AgentContext) -> str {
    return ctx.cwd or os.getcwd();
}

impl context_owner(ctx: AgentContext) -> str {
    return os.path.realpath(context_cwd(ctx)) + "\n" + ctx.session_id;
}
