impl request_error(code: int, body: str) -> str {
    detail: str = "";
    reason: str = "";
    try {
        payload: any = json.loads(body);
        problem: any = payload.get("error") if isinstance(payload, dict) else None;
        if isinstance(problem, dict) {
            detail = str(problem.get("message", "") or "")[:300];
            reason = str(problem.get("code", "") or "");
        }
    } except ValueError {}
    hint: str = "check authorization and account usage";
    if code == 401 {
        hint = "run /login openai and choose Authorize selected account again";
    } elif reason == "model_not_found" {
        hint = "choose another model with /model";
    }
    message: str = "ChatGPT request failed (HTTP " + str(code) + ")";
    if detail {
        message += ": " + detail;
    }
    return message + "; " + hint;
}

impl responses_body(
    model: str,
    thinking: str,
    messages: list[dict[str, any]],
    tools: list[dict[str, any]],
) -> dict[str, any] {
    inputs: list[dict[str, any]] = [];
    instructions: list[str] = [];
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
        if role == "system" and isinstance(content, str) {
            if not inputs {
                instructions.append(content);
                continue;
            }
            role = "developer";
        }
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
    body["instructions"] = "\n\n".join(instructions) or "You are Jackal, a coding assistant.";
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
    stage = "preparing the Codex request";
    try {
        payload = json.dumps(responses_body(model, thinking, messages, tools)).encode("utf-8");
        response: any = None;
        token: str = "";
        for attempt in range(2) {
            stage = "refreshing ChatGPT credentials";
            token = access_token(account_key, token);
            headers = codex_headers(token);
            headers["Content-Type"] = "application/json";
            headers["Accept"] = "text/event-stream";
            headers["OpenAI-Beta"] = "responses=experimental";
            req = urllib.request.Request(CODEX_BASE + "/responses", data=payload, headers=headers);
            stage = "opening the Codex stream";
            try {
                with released() {
                    response = urllib.request.urlopen(req, timeout=300.0);
                }
                break;
            } except urllib.error.HTTPError as rejected {
                if attempt != 0 or rejected.code != 401 {
                    raise;
                }
                rejected.close();
            }
        }
        stage = "reading the Codex stream";
        try {
            transport._notify_response(int(response.status), dict(response.headers));
            yield from consume_responses(response);
        } finally {
            response.close();
        }
    } except urllib.error.HTTPError as error {
        if stage == "refreshing ChatGPT credentials" {
            error.close();
            yield {"error": "ChatGPT token refresh failed (HTTP " + str(error.code)
                + "); run /login openai and choose Authorize selected account again"};
            return;
        }
        transport._notify_response(int(error.code), dict(error.headers));
        raw: bytes = b"";
        with released() {
            raw = error.read();
            error.close();
        }
        yield {"error": request_error(int(error.code), raw.decode("utf-8", "replace"))};
    } except TimeoutError {
        yield {"error": "Timed out while " + stage};
    } except urllib.error.URLError {
        yield {"error": "Network error while " + stage};
    } except Exception {
        yield {"error": "ChatGPT failed while " + stage};
    }
}
