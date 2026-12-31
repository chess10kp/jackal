impl print_event(kind: str, data: dict[str, any]) {
    if kind == "retry" {
        print("Retrying: " + str(data["message"]), file=sys.stderr);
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
            answer = session.prompt(sys.argv[3], transport, print_event);
            if session.failure {
                print(session.failure, file=sys.stderr);
                return 1;
            }
            print(answer);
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
        print(session.prompt(sys.argv[3], provider as Transport, print_event));
        return 0;
    } except ValueError as e {
        print(str(e), file=sys.stderr);
        return 2;
    }
}
