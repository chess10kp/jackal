"""Boots and disposes agent sessions, loading extensions and skills, resolving project trust, and queuing prompts."""

import os;
import time;

def _load_skills_boot;
def extensions_status -> ExtensionStatus;
def _resolve_project_trust(bridge: PluginBridge, cwd: str) -> dict[str, any];
def _load_decls(
    bridge: PluginBridge, reg: any, decls: list[ExtensionDecl], base_cwd: str
) -> int;
def _warm_sidecar(base_cwd: str);
def _background_command(args: dict[str, any]) -> str;
def _job_action(args: dict[str, any]) -> str;
def _with_diagnostics(handler: any, batch: bool) -> any;
def session_boot(
    sid: str = "",
    cwd: str = "",
    decls: list[any] | None = None,
    wait_budget_s: float = 5.0,
    interactive_ui: bool = False,
) -> ExtensionStatus;
def wait_extensions_ready(timeout_s: float = -1.0) -> ExtensionStatus;
def enqueue_prompt(message: str) -> int;

def drain_prompt_queue -> list[str];

def session_dispose;
