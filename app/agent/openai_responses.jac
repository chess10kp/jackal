"""OpenAI Responses client: request bodies, stream events and errors."""

import json;
import urllib.request;
import urllib.error;

def request_error(code: int, body: str) -> str;

def responses_body(
    model: str,
    thinking: str,
    messages: list[dict[str, any]],
    tools: list[dict[str, any]],
) -> dict[str, any];

glob OPENAI_API_URL: str = "https://api.openai.com/v1/responses";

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
