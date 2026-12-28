"""Bounded, local workspace facts for model requests, never session history."""

import os;
import re;
import shutil;
import hashlib;
import tempfile;

glob _TEST_RUNNERS: list[str] = [
    "python3 -m pytest", "python -m pytest", "pytest", "python3 tests/runtests.py",
    "python tests/runtests.py", "neojac test", "jac test", "npm test",
    "node --test", "cargo test", "go test"
];

def _enabled(cwd: str) -> bool;
def _markers(cwd: str) -> list[str];
def _runners(markers: list[str]) -> dict[str, str];
def _fingerprint(cwd: str, markers: list[str], runners: dict[str, str]) -> str;
def _record_path(cwd: str) -> str;
def _remember(cwd: str, runner: str, failed: bool);
def observe_command(cwd: str, cmd: str, code: int, output: str);
def _locations(cwd: str, task: str) -> list[str];
def _facts(cwd: str, task: str) -> str;
def preflight_context(cwd: str, messages: list[dict[str, any]]) -> str;
def with_preflight(messages: list[dict[str, any]], packet: str) -> list[dict[str, any]];
