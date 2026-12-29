"""Run Jackal's native suites, extension contract and black-box scenarios serially."""

import argparse;
import json;
import math;
import os;
import signal;
import subprocess;
import sys;
import tempfile;
import time;

def suite_commands(repo: str) -> dict[str, list[list[str]]];
def suite_groups(commands: dict[str, list[list[str]]]) -> dict[str, list[str]];
def run_command(argv: list[str], cwd: str, env: dict[str, str], timeout: int);
def run_suites(argv: list[str]) -> int;

with entry:__main__ {
    sys.exit(run_suites(sys.argv[1:]));
}
