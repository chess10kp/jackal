"""Streaming transports for each kind of provider, and model routing."""

import os;
import json;
import time;
import urllib.request;
import urllib.error;

obj Transport {
    has base_url: str = "https://api.openai.com/v1",
        api_key: str = "",
        model: str = "",
        thinking: str = "",
        role: str = "main";

    has hook_bridge: any = None,
        hook_timeout: float = 2.0;

    def _build_body(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> dict[str, any];

    def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
    def _notify_response(status: int, headers: dict[str, str]);
    def _record_usage(usage: dict[str, any], secs: float);
    def _open_stream(
        url: str, headers: dict[str, str], body: dict[str, any]
    ) -> Iterator[dict[str, any]];
    def _parse_events(lines: Iterator[str]) -> Iterator[dict[str, any]];
}

glob _mock_cursor: dict[str, int] = {};

def _mock_last_user(messages: list[dict[str, any]]) -> str;

def _mock_next_response(script_path: str) -> dict[str, any] | None;

obj MockTransport(Transport) {
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
}

def route_opt_in_hint(provider: str) -> str;

def provider_for(model: str) -> str;
def routed_model_id(provider: str, name: str) -> str;
def credential_error(model: str) -> str;
def make_transport(model: str = "", thinking: str = "", hook_bridge: any = None) -> Transport;

obj ProviderTransport(Transport) {
    has ext_bridge: any = None,
        ext_cfg: dict[str, any] = {};

    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
}

def make_ext_transport(
    bridge: PluginBridge | None, model_id: str, thinking: str = ""
) -> ProviderTransport | None;

obj ChatGPTTransport(Transport) {
    has account_key: str = "";
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
}

glob ANTHROPIC_MAX_TOKENS: int = 32000,
     ANTHROPIC_THINKING_BUDGETS: dict[str, int] = {
         "minimal": 1024, "low": 4096, "medium": 10000, "high": 24000, "xhigh": 30000
     };

def anthropic_messages(messages: list[dict[str, any]]) -> dict[str, any];
def anthropic_tools(tool_defs: list[dict[str, any]]) -> list[dict[str, any]];
def anthropic_usage(usage: dict[str, any]) -> dict[str, any];
def anthropic_parse(lines: Iterator[str]) -> Iterator[dict[str, any]];

obj AnthropicTransport(Transport) {
    override def _build_body(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> dict[str, any];
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
    override def _parse_events(lines: Iterator[str]) -> Iterator[dict[str, any]];
}
