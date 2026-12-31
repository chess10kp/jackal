impl read_packet -> dict[str, any] {
    with released() {
        line = sys.stdin.readline();
    }
    if not line {
        raise EOFError("experiment controller disconnected");
    }
    return json.loads(line);
}

impl PipeTransport.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    print(json.dumps({"messages": messages, "tools": tool_defs}), flush=True);
    yield read_packet();
}

impl run_branch {
    start = read_packet();
    messages: list[dict[str, any]] = start.get("messages", []);
    if not messages {
        messages.append({"role": "system", "content": SYSTEM_PROMPT});
        messages.append({"role": "user", "content": str(start["task"])});
    }
    def observe(kind: str, data: dict[str, any]) {
        if kind in ("error", "loop_limit") {
            print(json.dumps({"event": kind, "data": data}), flush=True);
        }
    }
    specs = [s for s in tool_specs() if s.name == "run_command"];
    answer = react_loop(
        messages, specs, PipeTransport(), observe, max_iters=int(start["iterations"]), max_retries=0
    );
    print(json.dumps({"answer": answer}), flush=True);
}
