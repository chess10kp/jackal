impl ScriptedReply.generate(messages: list[dict[str, any]], emit: any) -> str {
    for chunk in self.chunks {
        emit("chunk", {"content": chunk});
    }
    return "".join(self.chunks);
}

impl CodingSession.prompt(text: str, generate: any, emit: any) -> str {
    if self.busy {
        raise ValueError("a turn is already active");
    }
    self.busy = True;
    try {
        self.messages.append({"role": "user", "content": text});
        answer: str = generate(self.messages, emit);
        self.messages.append({"role": "assistant", "content": answer});
        return answer;
    } finally {
        self.busy = False;
    }
}
