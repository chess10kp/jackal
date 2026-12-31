impl ScriptedReply.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    for chunk in self.chunks {
        yield {"content": chunk};
    }
}

impl CodingSession.prompt(text: str, transport: Transport, emit: any) -> str {
    if self.busy {
        raise ValueError("a turn is already active");
    }
    self.busy = True;
    try {
        if self.registry is None {
            self.registry = default_registry();
        }
        if not self.messages {
            self.messages.append({"role": "system", "content": SYSTEM_PROMPT});
        }
        self.messages.append({"role": "user", "content": text});
        return react_loop(
            self.messages, [], transport, emit, max_iters=self.max_iters, reg=self.registry
        );
    } finally {
        self.busy = False;
    }
}
