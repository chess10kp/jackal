impl ScriptedReply.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    for chunk in self.chunks {
        yield {"content": chunk};
    }
}

impl CodingSession.restore(store: ConversationStore) {
    if self.active is not None or self.messages {
        raise ValueError("restore requires an empty session");
    }
    history = store.load();
    interrupted = store.recover();
    if interrupted {
        history.append({"role": "assistant", "content": interrupted, "stopReason": "interrupted"});
        store.save(history);
    }
    self.messages.append({"role": "system", "content": SYSTEM_PROMPT});
    self.messages.extend(history);
    self.store = store;
    self.durable = True;
}

impl CodingSession.begin(steer: any = None) -> TurnCancel {
    if self.active is not None {
        raise ValueError("a turn is already active");
    }
    self.serial += 1;
    token = TurnCancel(turn_id=str(self.serial), steer=steer);
    self.active = token;
    self.failure = "";
    self.status = "starting";
    return token;
}

impl CodingSession.cancel -> bool {
    token = self.active;
    if token is None or token.cancelled {
        return False;
    }
    token.cancelled = True;
    return True;
}

impl CodingSession.generate(transport: Transport, emit: any, bridge: any = None) -> str {
    token = self.active;
    if token is None or self.status != "starting" {
        raise ValueError("no pending turn");
    }
    self.status = "streaming";
    partial: list[str] = [];
    context = self.messages;
    for msg in self.messages {
        if msg.get("stopReason") in ("interrupted", "failed") {
            context = [m for m in self.messages if m.get("stopReason") not in ("interrupted", "failed")];
            break;
        }
    }
    start = len(context);
    store = self.store;
    next_save: list[float] = [0.0];
    def receive(kind: str, data: dict[str, any]) {
        if self.active is not token or self.status in ("failed", "interrupted", "completed") {
            return;
        }
        data["turn_id"] = token.turn_id;
        if kind == "chunk" {
            self.status = "streaming";
            partial.append(str(data["content"]));
            if store is not None and time.monotonic() >= next_save[0] {
                store.checkpoint("".join(partial));
                next_save[0] = time.monotonic() + 1.0;
            }
        } elif kind == "retry" {
            self.status = "retrying";
            partial.clear();
            if store is not None {
                store.clear_checkpoint();
                next_save[0] = 0.0;
            }
        } elif kind == "tool_call" {
            self.status = "tools";
            partial.clear();
            if store is not None {
                store.clear_checkpoint();
                next_save[0] = 0.0;
            }
        } elif kind == "tool_result" and self.durable and store is not None {
            if context is self.messages {
                store.save(self.messages[1:]);
            } else {
                store.save(self.messages[1:] + context[start:]);
            }
        } elif kind in ("error", "cancelled", "loop_limit") {
            self.status = "interrupted" if kind == "cancelled" else "failed";
            self.failure = str(data.get("message", "cancelled" if kind == "cancelled" else "iteration limit reached"));
        }
        emit(kind, data);
    }
    try {
        answer = react_loop(
            context, [], transport, receive, max_iters=self.max_iters, reg=self.registry,
            bridge=bridge, max_retries=self.retries, cancel=token
        );
        if not self.failure {
            self.status = "completed";
        }
        return answer;
    } finally {
        if context is not self.messages {
            for i in range(start, len(context)) {
                self.messages.append(context[i]);
            }
        }
        if self.status in ("interrupted", "failed") and partial {
            self.messages.append({
                "role": "assistant", "content": "".join(partial), "stopReason": self.status
            });
        }
    }
}

impl CodingSession.prompt(text: str, transport: Transport, emit: any) -> str {
    self.begin();
    try {
        if self.registry is None {
            self.registry = default_registry();
        }
        if not self.messages {
            self.messages.append({"role": "system", "content": SYSTEM_PROMPT});
        }
        self.messages.append({"role": "user", "content": text});
        store = self.store;
        if self.durable and store is not None {
            store.save(self.messages[1:]);
        }
        try {
            return self.generate(transport, emit);
        } finally {
            if self.durable and store is not None {
                store.save(self.messages[1:]);
            }
        }
    } finally {
        self.active = None;
    }
}
