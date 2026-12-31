"""A conversation owns its history and accepts one foreground prompt at a time."""

import time;

obj ScriptedReply(Transport) {
    has chunks: list[str] = [];
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
}

obj CodingSession {
    has messages: list[dict[str, any]] = [],
        active: TurnCancel | None = None,
        serial: int = 0,
        status: str = "idle",
        failure: str = "",
        retries: int = 2,
        store: ConversationStore | None = None,
        durable: bool = False,
        registry: ToolRegistry | None = None,
        max_iters: int = 30;
    def restore(store: ConversationStore);
    def begin(steer: any = None) -> TurnCancel;
    def cancel -> bool;
    def generate(transport: Transport, emit: any, bridge: any = None) -> str;
    def prompt(text: str, transport: Transport, emit: any) -> str;
}
