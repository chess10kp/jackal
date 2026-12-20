"""Collects and resolves skill, prompt, and theme paths declared by extensions, tracking warnings for unsupported ones."""

import os;

glob EXT_SKILL_PATHS: list[str] = [],
     EXT_PROMPT_PATHS: list[str] = [],
     EXT_THEME_PATHS: list[str] = [],
     EXT_RESOURCE_WARNINGS: list[str] = [];

def reset_extension_resources;
def absolute_resource_path(raw: any, base_cwd: str = "") -> str;
def collect_extension_resources(
    results: list[any], base_cwd: str = ""
) -> dict[str, list[str]];
def extension_skill_paths -> list[str];
def extension_prompt_paths -> list[str];
def extension_theme_paths -> list[str];
def extension_resource_warnings -> list[str];
def extension_resource_notes -> list[str];
