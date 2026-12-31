impl print_event(kind: str, data: dict[str, any]) {
    if kind == "chunk" {
        sys.stdout.write(str(data["content"]));
        sys.stdout.flush();
    }
}

impl main -> int {
    if len(sys.argv) != 4 or sys.argv[1] != "--script" {
        print("Usage: jackal_cli --script JSON_CHUNKS PROMPT", file=sys.stderr);
        return 2;
    }
    try {
        raw: any = json.loads(sys.argv[2]);
        if not isinstance(raw, list) or not raw {
            raise ValueError("expected a non-empty array of text chunks");
        }
        chunks: list[str] = [];
        for chunk in raw {
            if not isinstance(chunk, str) {
                raise ValueError("expected text chunks");
            }
            chunks.append(str(chunk));
        }
        provider = ScriptedReply(chunks=chunks);
        session = CodingSession();
        session.prompt(sys.argv[3], provider.generate, print_event);
        print("");
        return 0;
    } except ValueError as e {
        print(str(e), file=sys.stderr);
        return 2;
    }
}
