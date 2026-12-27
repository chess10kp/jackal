"""Finds Pi-compatible extensions in user and project folders."""

import os;
import re;

def pi_extension_roots(cwd: str = "") -> list[str];
def pi_project_extension_roots(cwd: str = "") -> list[str];
def _pi_extension_id(path: str, base_dir: str) -> str;
def discover_pi_extensions(cwd: str = "") -> list[ExtensionDecl];
def all_extension_decls(cwd: str = "") -> list[ExtensionDecl];
def merge_extension_decls(
    base: list[ExtensionDecl], extra: list[ExtensionDecl]
) -> list[ExtensionDecl];
