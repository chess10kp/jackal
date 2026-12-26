"""Manage Jackal's detached Git checkouts without changing the process working directory."""

import os;
import re;
import subprocess;
import uuid;

def _worktree_git(cwd: str, args: list[str]) -> str;
def _worktree_dir(cwd: str) -> str;
def _worktree_path(base: str, name: str) -> str;
def _add_worktree(cwd: str, name: str) -> str;
def _managed_worktrees(cwd: str, base: str) -> list[str];
def _remove_worktree(cwd: str, base: str, name: str) -> str;
def create_worktree(cwd: str) -> str;
def worktree_command(cwd: str, command: str) -> str;
