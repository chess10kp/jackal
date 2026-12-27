import base64;
impl _b64url_json(part: str) -> any {
    pad: int = (4 - len(part) % 4) % 4;
    padded: str = part + ("=" * pad);
    try {
        raw: any = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8"));
    } except Exception {
        return None;
    }
    return raw;
}

impl jwt_payload(token: str) -> dict[str, any] {
    parts: list[str] = str(token).split(".");
    if len(parts) < 2 {
        return {};
    }
    raw: any = _b64url_json(parts[1]);
    if isinstance(raw, dict) {
        return raw;
    }
    return {};
}

impl responses_target(token: str) -> dict[str, any] {
    claims = jwt_payload(token);
    auth: any = claims.get("https://api.openai.com/auth", None);
    account_id: str = "";
    if isinstance(auth, dict) {
        candidate: any = auth.get("chatgpt_account_id", "");
        if isinstance(candidate, str) {
            account_id = candidate;
        }
    }
    scope: any = claims.get("scope", "");
    scopes: list[str] = [];
    if isinstance(scope, str) {
        scopes = scope.split();
    }
    plan: bool = account_id != "" or "chatgpt.tokens.use.direct" in scopes;
    url: str = OPENAI_API_URL;
    if plan {
        url = CHATGPT_BACKEND_URL;
    }
    return {"url": url, "plan": plan, "account_id": account_id};
}

impl responses_body(
    model: str,
    thinking: str,
    messages: list[dict[str, any]],
    tools: list[dict[str, any]],
    plan: bool = False,
) -> dict[str, any] {
    inputs: list[dict[str, any]] = [];
    for message in messages {
        role = str(message.get("role", "user"));
        if role == "tool" {
            inputs.append({
                "type": "function_call_output",
                "call_id": message.get("tool_call_id", ""),
                "output": str(message.get("content", "")),
            });
            continue;
        }
        content: any = message.get("content");
        if isinstance(content, str) and content {
            inputs.append({"role": role, "content": content});
        } elif isinstance(content, list) {
            blocks: list[dict[str, any]] = [];
            for block in content {
                if block.get("type") == "text" {
                    blocks.append({
                        "type": "output_text" if role == "assistant" else "input_text",
                        "text": block.get("text", ""),
                    });
                } elif block.get("type") == "image_url" {
                    image: any = block.get("image_url", {});
                    blocks.append({"type": "input_image", "image_url": image.get("url", "")});
                } else {
                    raise ValueError("Unsupported message content for ChatGPT");
                }
            }
            if blocks {
                inputs.append({"role": role, "content": blocks});
            }
        }
        for call in message.get("tool_calls", []) {
            function: dict[str, any] = call.get("function", {});
            inputs.append({
                "type": "function_call",
                "call_id": call.get("id", ""),
                "name": function.get("name", ""),
                "arguments": function.get("arguments", "{}"),
            });
        }
    }
    body: dict[str, any] = {"model": model, "input": inputs, "stream": True, "store": False};
    if plan {
        body["include"] = ["reasoning.encrypted_content"];
    }
    definitions: list[dict[str, any]] = [];
    for tool in tools {
        function: dict[str, any] = tool.get("function", {});
        definitions.append({
            "type": "function",
            "name": function.get("name", ""),
            "description": function.get("description", ""),
            "parameters": function.get("parameters", {}),
            "strict": False,
        });
    }
    if definitions {
        body["tools"] = definitions;
    }
    if thinking and thinking != "off" {
        body["reasoning"] = {"effort": thinking};
    }
    return body;
}

impl normalize_response(event: dict[str, any], state: dict[str, any]) -> dict[str, any] {
    kind = str(event.get("type", ""));
    if kind in ["response.output_text.delta", "response.refusal.delta"] {
        return {"content": str(event.get("delta", ""))};
    }
    if kind == "response.output_item.done" {
        item: any = event.get("item", {});
        if item.get("type") == "function_call" {
            calls: any = state["calls"];
            calls.append({
                "id": str(item.get("call_id", "")),
                "type": "function",
                "function": {
                    "name": str(item.get("name", "")),
                    "arguments": str(item.get("arguments", "")),
                },
            });
        }
    }
    if kind == "response.completed" {
        response: any = event.get("response", {});
        if response.get("status") != "completed" {
            state["failed"] = True;
            return {"error": "ChatGPT response did not complete"};
        }
        state["completed"] = True;
    }
    if kind in ["response.failed", "response.incomplete", "error"] {
        state["failed"] = True;
        return {
            "error": "ChatGPT response failed or was incomplete; check account usage and retry",
        };
    }
    return {};
}

impl consume_responses(lines: any) -> Iterator[dict[str, any]] {
    state: dict[str, any] = {"calls": [], "completed": False, "failed": False};
    data: list[str] = [];
    try {
        source: any = iter(lines);
        while True {
            raw: any = None;
            with released() {
                raw = next(source, None);
            }
            if raw is None {
                break;
            }
            line = raw.decode("utf-8").rstrip("\r\n");
            if line.startswith("data:") {
                data.append(line[5:].lstrip(" "));
            } elif not line and data {
                payload = "\n".join(data);
                data.clear();
                if payload == "[DONE]" {
                    break;
                }
                event: any = json.loads(payload);
                if not isinstance(event, dict) {
                    raise ValueError("Invalid ChatGPT event");
                }
                chunk = normalize_response(event, state);
                if chunk {
                    yield chunk;
                }
                if state["failed"] {
                    return;
                }
                if state["completed"] {
                    break;
                }
            }
        }
        if not state["completed"] {
            yield {
                "error": "ChatGPT stream ended before completion; partial output was not accepted",
            };
        } elif state["calls"] {
            yield {"tool_calls": state["calls"]};
        }
    } except Exception {
        yield {"error": "ChatGPT returned an invalid or interrupted response stream"};
    }
}

impl responses_stream(
    model: str,
    thinking: str,
    messages: list[dict[str, any]],
    tools: list[dict[str, any]],
    transport: any,
    account_key: str = "",
) -> Iterator[dict[str, any]] {
    try {
        token: str = access_token(account_key);
        target = responses_target(token);
        plan: bool = bool(target.get("plan", False));
        body = responses_body(model, thinking, messages, tools, plan);
        headers: dict[str, str] = {
            "Content-Type": "application/json",
            "Accept": "text/event-stream",
            "Authorization": "Bearer " + token,
        };
        if plan {
            headers["originator"] = CHATGPT_ORIGINATOR;
            headers["OpenAI-Beta"] = "responses=experimental";
            account_id = str(target.get("account_id", ""));
            if account_id {
                headers["chatgpt-account-id"] = account_id;
            }
        }
        req = urllib.request.Request(
            str(target.get("url", OPENAI_API_URL)),
            data=json.dumps(body).encode("utf-8"),
            headers=headers,
        );
        response: any = None;
        with released() {
            response = urllib.request.urlopen(req, timeout=90.0);
        }
        try {
            transport._notify_response(int(response.status), dict(response.headers));
            yield from consume_responses(response);
        } finally {
            response.close();
        }
    } except urllib.error.HTTPError as error {
        transport._notify_response(int(error.code), dict(error.headers));
        hint: str = "check authorization and account usage";
        if int(error.code) in (401, 403) {
            hint = "sign in again with /login openai";
        }
        yield {
            "error": "ChatGPT request failed (HTTP " + str(error.code) + "); " + hint,
        };
    } except Exception {
        yield {"error": "ChatGPT request failed; check /login openai and network access"};
    }
}
