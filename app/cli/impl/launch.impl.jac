impl print_event(kind: str, data: dict[str, any]) {
    if kind == "retry" {
        print("Retrying: " + str(data["message"]), file=sys.stderr);
    }
}

impl main -> int {
    if len(sys.argv) not in (4, 6) or sys.argv[1] not in ("--script", "--model")
    or (len(sys.argv) == 6 and sys.argv[3] != "--session") {
        print("Usage: jackal_cli (--script JSON_CHUNKS | --model MODEL) [--session sess_123] PROMPT", file=sys.stderr);
        return 2;
    }
    try {
        session = CodingSession();
        if len(sys.argv) == 6 {
            session.restore(ConversationStore(cwd=os.getcwd(), sid=sys.argv[4]));
        }
        if sys.argv[1] == "--model" {
            hydrate_auth_environment();
            model = sys.argv[2];
            error = credential_error(model);
            if error {
                raise ValueError(error);
            }
            transport = make_transport(model);
            def current -> AgentContext {
                return AgentContext(
                    cwd=os.getcwd(), model=model, thinking=transport.thinking, registry=session.registry,
                    session_id=sys.argv[4] if len(sys.argv) == 6 else "", active_cancel=session.active
                );
            }
            session.registry = native_tools(AgentContext(source=current));
            try {
                answer = session.prompt(sys.argv[-1], transport, print_event);
            } finally {
                shutdown_jobs();
                stop_language_servers();
            }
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
        print(session.prompt(sys.argv[-1], provider as Transport, print_event));
        return 0;
    } except ValueError as e {
        print(str(e), file=sys.stderr);
        return 2;
    }
}
