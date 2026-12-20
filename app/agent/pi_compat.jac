"""Scans impl sources for fired Pi hook events and reports any not declared in the Pi compatibility surface."""

import json;
import os;
import re;

glob PI_SURFACE_GROUPS: list[str] = ["api", "ctx", "command_ctx", "tool_ctx", "ui"],
     PI_EVENT_SOURCES: list[str] = ["agent/impl", "tui/impl", "impl"];

def _call_span(text: str, start: int) -> str;
def impl_sources(app_root: str) -> list[str];
def fired_pi_events(sources: list[str]) -> list[str];
def unknown_fired_events(fired: list[str], declared: list[str]) -> list[str];
