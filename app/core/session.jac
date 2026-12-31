"""A conversation owns its history and accepts one foreground prompt at a time."""

obj ScriptedReply(Transport) {
    has chunks: list[str] = [];
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
}

obj CodingSession {
    has messages: list[dict[str, any]] = [],
        busy: bool = False,
        registry: ToolRegistry | None = None,
        max_iters: int = 30;
    def prompt(text: str, transport: Transport, emit: any) -> str;
}
