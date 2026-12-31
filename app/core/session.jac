"""A conversation owns its history and accepts one foreground prompt at a time."""

obj ScriptedReply {
    has chunks: list[str];
    def generate(messages: list[dict[str, any]], emit: any) -> str;
}

obj CodingSession {
    has messages: list[dict[str, any]] = [],
        busy: bool = False;
    def prompt(text: str, generate: any, emit: any) -> str;
}
