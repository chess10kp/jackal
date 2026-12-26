"""Manage user-installed Pi extension packages independently of project discovery."""

import json;
import os;
import re;
import shlex;
import shutil;
import subprocess;
import tempfile;

glob PACKAGE_USAGE: str = "Usage: /package install <directory|npm:name[@version]|git:https://host/path[#ref]|git:file:///path[#ref]|git:/path[#ref]> | list | enable <name> | disable <name> | remove <name> | update [name]",
     PACKAGE_NAME: str = r"(?:@[a-zA-Z0-9][a-zA-Z0-9_.-]*/)?[a-zA-Z0-9][a-zA-Z0-9_.-]*",
     PI_EXTENSION_ENTRIES: list[str] = ["index.ts", "index.mts", "index.js", "index.mjs", "index.cjs", "extension.ts", "extension.js", "extension.mjs"],
     PI_EXTENSION_SUFFIXES: list[str] = [".ts", ".mts", ".js", ".mjs", ".cjs"];

def pi_extension_entry(path: str) -> str;
def _package_home -> str;
def _package_records -> dict[str, any];
def _git_package(stage: str, source: str) -> str;
def _publish_package(data: dict[str, any], create: bool);
def _package_entries(path: str, manifest: dict[str, any]) -> list[str];
def _stage_package(stage: str, source: str) -> dict[str, any];
def _install_package(source: str, previous: any = None) -> str;
def installed_package_decls -> list[ExtensionDecl];
def package_command(cwd: str, command: str) -> str;
