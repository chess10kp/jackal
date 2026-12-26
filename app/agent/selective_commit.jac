"""Preview and commit literal files or numbered working-tree hunks using a private Git index."""

import hashlib;
import json;
import os;
import re;
import shlex;
import shutil;
import subprocess;
import tempfile;

def commit_parameters -> dict[str, any];
def commit_tool(args: dict[str, any]) -> str;
def commit_command(cwd: str, command: str) -> str;
def _commit_request(cwd: str, args: dict[str, any]) -> str;
def _commit_boundary(path: str, boundary: str) -> str;
def _commit_git(repo: str, argv: list[str], idx: str = "", data: str = "") -> str;
def _commit_selection(patch: str, hunks: list[int]) -> tuple[str, str];
def _commit_plan(repo: str, index_path: str, paths: list[str], hunks: list[int], token: str, message: str, tmp: str) -> str;
def _commit_publish(repo: str, index_path: str, paths: list[str], head: str, base: str, tree: str, message: str, tmp: str) -> str;
