"""Parent-scoped background agent transcripts and durable job results."""

import os;
import json;
import re;
import tempfile;
import fcntl;
import time;

def _agent_dir(cwd: str, sid: str) -> str;
def _agent_path(folder: str, job_id: str) -> str;
def _agent_load(path: str) -> dict[str, any];
def _agent_scrub(value: any, secrets: list[str]) -> any;
def _agent_save(path: str, record: dict[str, any]);
def _agent_history(messages: list[dict[str, any]]) -> list[dict[str, any]];
def _agent_latest(folder: str, agent_id: str) -> str;
def _agent_lock(folder: str, agent_id: str) -> any;
def _agent_status(folder: str, record: dict[str, any]) -> str;
def agent_resume_record(cwd: str, sid: str, job_id: str) -> dict[str, any];
def agent_enqueue(prep: dict[str, any], job_id: str);
def agent_checkpoint(prep: dict[str, any], messages: list[dict[str, any]]);
def agent_transition(prep: dict[str, any], job_id: str, status: str, result: str, error: str, collected: bool);
def _agent_folder(ctx: AgentContext | None) -> str;
def agent_job_view(ctx: AgentContext | None, job_id: str, full: bool) -> str;
def agent_sessions_command(ctx: AgentContext, line: str) -> str;
