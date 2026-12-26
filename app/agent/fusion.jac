"""Race isolated subagents against one snapshot and keep their verified patches for explicit review and application."""

import os;
import re;
import shlex;
import threading;
import uuid;

obj _Fusion {
    has id: str,
        cwd: str,
        base: str,
        gate: str,
        task: str,
        rows: list[dict[str, any]];
}

glob _FUSIONS: dict[str, _Fusion] = {},
     _FUSION_LOCK: any = threading.Lock(),
     _FUSION_USAGE: str = "Usage: /fuse N \"check command\" task... (N = 2..4) | /fuse status|diff|apply|cancel ID [candidate] | /fuse";

def start_fusion(cwd: str, count: int, gate: str, task: str) -> str;
def fusion_command(cwd: str, command: str) -> str;
def _submit_candidate(run: _Fusion, row: dict[str, any], number: int);
def _check_candidate(run: _Fusion, row: dict[str, any], workspace: str, cancel: any) -> str;
def _fusion_summary(run: _Fusion, rows: list[dict[str, any]]) -> str;
def _fusion_action(run: _Fusion, action: str, index: int) -> str;
