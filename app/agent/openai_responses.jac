"""OpenAI Responses API client that routes by JWT claims, builds request bodies, and normalizes streamed events."""

import json;
import urllib.request;
import urllib.error;

def _b64url_json(part: str) -> any;

def responses_body(
    model: str,
    thinking: str,
    messages: list[dict[str, any]],
    tools: list[dict[str, any]],
    plan: bool = False,
) -> dict[str, any];

glob CHATGPT_BACKEND_URL: str = "https://chatgpt.com/backend-api/codex/responses";

glob OPENAI_API_URL: str = "https://api.openai.com/v1/responses";

glob CHATGPT_ORIGINATOR: str = "pi";

def jwt_payload(token: str) -> dict[str, any];

def responses_target(token: str) -> dict[str, any];

def normalize_response(event: dict[str, any], state: dict[str, any]) -> dict[str, any];

def responses_stream(
    model: str,
    thinking: str,
    messages: list[dict[str, any]],
    tools: list[dict[str, any]],
    transport: any,
    account_key: str = "",
) -> Iterator[dict[str, any]];

def consume_responses(lines: any) -> Iterator[dict[str, any]];
