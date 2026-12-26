"""Manage Jackal's detached Git checkouts without changing the process working directory."""

import os;
import re;
import subprocess;
import tempfile;
import uuid;

def _worktree_bytes(cwd: str, args: list[str], idx: str = "", data: bytes = b"") -> bytes;
def _worktree_git(cwd: str, args: list[str]) -> str;
def _worktree_dir(cwd: str) -> str;
def _worktree_path(base: str, name: str) -> str;
def _add_worktree(cwd: str, name: str, rev: str = "HEAD") -> str;
def _managed_worktrees(cwd: str, base: str) -> list[str];
def _remove_worktree(cwd: str, base: str, name: str) -> str;
def create_worktree(cwd: str) -> str;
def worktree_command(cwd: str, command: str) -> str;

def _fusion_repo(cwd: str, base: str) -> str;
def _fusion_snapshot(repo: str, idx: str);
def _fusion_diff(repo: str, idx: str, base: str) -> tuple[bytes, list[str]];
def fusion_base(cwd: str) -> str;
def create_candidate(cwd: str, base: str) -> str;
def candidate_patch(cwd: str, workspace: str, base: str) -> bytes;
def apply_candidate(cwd: str, base: str, patch: bytes) -> str;
