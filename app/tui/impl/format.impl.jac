impl format_turn(role: str, body: str) -> str {
    text = body.rstrip("\n");
    if not text {
        return "";
    }
    if role == "tool" {
        lines: list[str] = [];
        for line in text.split("\n") {
            lines.append(line or "");
        }
        return "\n".join(lines);
    }
    lines: list[str] = [];
    first: bool = True;
    for line in text.split("\n") {
        if first {
            lines.append(("› " if role == "user" else "") + line);
            first = False;
        } else {
            lines.append(("  " + line) if role == "user" and line else line);
        }
    }
    return "\n".join(lines);
}

impl format_tool_call(tool: str, args: dict[str, any]) -> str {
    name = str(tool);
    if not isinstance(args, dict) or not args {
        return "⏺ " + name;
    }
    out: list[str] = ["⏺ " + name];
    for pair in args.items() {
        key = str(pair[0]);
        val = str(pair[1]);
        if len(val) > 76 {
            val = val[:73] + "…";
        }
        out.append("    " + key + " " + val);
    }
    return "\n".join(out);
}

impl format_tool_result(result_preview: str) -> str {
    if result_preview == "(no output)" {
        return "  ↳ (empty)";
    }
    lines: list[str] = [];
    first: bool = True;
    for line in result_preview.split("\n") {
        if first {
            lines.append("  ↳ " + line);
            first = False;
        } else {
            lines.append("    " + line);
        }
    }
    return "\n".join(lines);
}
