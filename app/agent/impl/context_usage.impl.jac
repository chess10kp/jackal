impl estimate_tokens(text: str) -> int {
    if not text {
        return 0;
    }
    return (len(text) + CHARS_PER_TOKEN - 1) // CHARS_PER_TOKEN;
}

impl _message_to_text(message: dict[str, any]) -> str {
    content: any = message.get("content");
    if isinstance(content, str) {
        return content;
    }
    if isinstance(content, list) {
        parts: list[str] = [];
        for part in content {
            if isinstance(part, str) {
                parts.append(part);
            } elif isinstance(part, dict) {
                if part.get("type") == "text" and part.get("text") {
                    parts.append(str(part.get("text")));
                } else {
                    parts.append(json.dumps(part));
                }
            } else {
                parts.append(str(part));
            }
        }
        return "\n".join(parts);
    }
    if content is not None {
        return json.dumps(content);
    }
    return "";
}

impl estimate_messages_tokens(messages: list[dict[str, any]]) -> int {
    total = 0;
    for msg in messages {
        if isinstance(msg, dict) {
            total += estimate_tokens(_message_to_text(msg));
            total += 4;
        }
    }
    return total;
}

impl compute_context_usage(
    messages: list[dict[str, any]], context_max_override: any = None
) -> dict[str, int] {
    used = estimate_messages_tokens(messages);
    max_tokens: int = DEFAULT_CONTEXT_MAX;
    if isinstance(context_max_override, int) and context_max_override > 0 {
        max_tokens = context_max_override;
    }
    percent = min(100, round((used / max_tokens) * 100));
    return {"used": used, "max": max_tokens, "percent": percent};
}
