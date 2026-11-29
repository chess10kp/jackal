def _say(args: any, ctx: any) -> any {
    return "hello " + str(args.get("name", "world"));
}

def _on_start(event: any, ctx: any) -> any {
    return {"systemPrompt": "be brief"};
}

def activate(pi: any) -> None {
    pi.registerTool({"name": "say", "description": "say hello", "execute": _say});
    pi.registerCommand("hi", {"description": "greet", "handler": _hi});
    pi.on("session_start", _on_start);
}

def _hi(args: str, ctx: any) -> any {
    return "hi " + str(args);
}
