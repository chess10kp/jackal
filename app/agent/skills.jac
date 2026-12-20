"""Loads and caches agent skills, formats them into the system prompt catalog, and expands /skill: commands."""

import os;
import tempfile;
import shutil;

glob SKILLS_CACHE: list[dict[str, any]] = [],
     SKILLS_DIAGNOSTICS: list[dict[str, any]] = [],
     SKILLS_LOADED: bool = False;

def _escape_xml(s: str) -> str;
def format_skills_for_prompt(skills: list[dict[str, any]]) -> str;
def append_skills_to_prompt(system_prompt: str, skills: list[dict[str, any]]) -> str;
def expand_skill_command(text: str, skills: list[dict[str, any]]) -> str;
def load_skill_by_dir(dir_name: str, package_root: str = "") -> str;
def skill_read_allowlist(skills: list[dict[str, any]]) -> dict[str, list[str]];

def cached_skills -> list[dict[str, any]];

def skills_diagnostics -> list[dict[str, any]];

def reload_skills -> list[dict[str, any]];

def refresh_skills -> list[dict[str, any]];

def skill_catalog -> str;

def skill_names -> list[str];
