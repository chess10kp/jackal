"""Black-box Jackal CLI and PTY scenarios driven against scripted mock steps."""

import json;
import os;
import subprocess;

glob ESC: str = "\x1b",
     BACKSPACE: str = "\x7f";

def require(ok: bool, message: str);

def scenario_cli(d: Driver);
def scenario_editor(d: Driver);
def scenario_extension(d: Driver);
def scenario_context(d: Driver);
def scenario_tools(d: Driver);
def scenario_recovery(d: Driver);
def scenario_overlay(d: Driver);
def scenario_navigate(d: Driver);
def scenario_long_reply(d: Driver);
def scenario_history(d: Driver);
def scenario_permissions(d: Driver);
def scenario_accounts(d: Driver);

def scenario_table -> dict[str, any];

def scenario_names -> list[str];

def run_scenario(name: str, binary: str, samples: dict[str, list[float]]);
