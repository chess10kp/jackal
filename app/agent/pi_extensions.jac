"""Discovers Pi-compatible JS/TS extensions across user and project directories and merges their declarations."""

import json;
import os;
import re;

glob PI_EXTENSION_ENTRIES: list[str] = [
    "index.ts",
    "index.mts",
    "index.js",
    "index.mjs",
    "index.cjs",
    "extension.ts",
    "extension.js",
    "extension.mjs",
],
     PI_EXTENSION_SUFFIXES: list[str] = [".ts", ".mts", ".js", ".mjs", ".cjs"];

def pi_extension_roots(cwd: str = "") -> list[str];
def pi_project_extension_roots(cwd: str = "") -> list[str];
def pi_extension_entry(path: str) -> str;
def _pi_extension_id(path: str, base_dir: str) -> str;
def discover_pi_extensions(cwd: str = "") -> list[ExtensionDecl];
def all_extension_decls(cwd: str = "") -> list[ExtensionDecl];
def merge_extension_decls(
    base: list[ExtensionDecl], extra: list[ExtensionDecl]
) -> list[ExtensionDecl];
