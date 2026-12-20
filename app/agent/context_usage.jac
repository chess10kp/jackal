"""Estimates how many tokens a conversation uses and how full the context window is."""

import json;

glob CHARS_PER_TOKEN: int = 4,
     DEFAULT_CONTEXT_MAX: int = 128000;

def estimate_tokens(text: str) -> int;

def _message_to_text(message: dict[str, any]) -> str;

def estimate_messages_tokens(messages: list[dict[str, any]]) -> int;

def compute_context_usage(
    messages: list[dict[str, any]], context_max_override: any = None
) -> dict[str, int];
