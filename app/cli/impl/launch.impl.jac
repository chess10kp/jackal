impl print_event(kind: str, data: dict[str, any]) {
    if kind == "chunk" {
        sys.stdout.write(str(data["content"]));
        sys.stdout.flush();
    }
}

impl main -> int {
    if len(sys.argv) != 4 or sys.argv[1] not in ("--script", "--model") {
        print("Usage: jackal_cli (--script JSON_CHUNKS | --model MODEL) PROMPT", file=sys.stderr);
        return 2;
    }
    try {
        session = CodingSession();
        if sys.argv[1] == "--model" {
            hydrate_auth_environment();
            model = sys.argv[2];
            error = credential_error(model);
            if error {
                raise ValueError(error);
            }
            transport = make_transport(model);
            def generate(messages: list[dict[str, any]], emit: any) -> str {
                parts: list[str] = [];
                for chunk in transport.stream(messages, []) {
                    if "error" in chunk {
                        raise ValueError(str(chunk["error"]));
                    }
                    if chunk.get("content") {
                        parts.append(str(chunk["content"]));
                        emit("chunk", chunk);
                    }
                }
                return "".join(parts);
            }
            session.prompt(sys.argv[3], generate, print_event);
            print("");
            return 0;
        }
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
        session.prompt(sys.argv[3], provider.generate, print_event);
        print("");
        return 0;
    } except ValueError as e {
        print(str(e), file=sys.stderr);
        return 2;
    }
}
