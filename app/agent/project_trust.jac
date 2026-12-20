"""Manages per-project trust decisions stored in trust.json, gating loading of project-local settings and resources."""

import json;
import os;

glob TRUST_REQUIRED_RESOURCES: list[str] = [
    "settings.json",
    "mcp.json",
    "extensions",
    "skills",
    "prompts",
    "themes",
    "SYSTEM.md",
    "APPEND_SYSTEM.md",
],
     TRUST_ENV: str = "JACKAL_TRUST_PROJECT";

def canonical_path(path: str) -> str;
def trust_agent_dirs -> list[str];
def trust_file_paths -> list[str];
def read_trust_store(path: str) -> dict[str, any];
def nearest_trust_entry(store: dict[str, any], cwd: str) -> any;
def stored_trust_decision(cwd: str) -> any;
def remember_trust(cwd: str, trusted: bool) -> bool;
def trust_env_override -> any;
def default_project_trust -> str;
def has_project_resources(cwd: str) -> bool;
def trust_note(cwd: str) -> str;
