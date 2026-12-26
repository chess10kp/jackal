"""Background job runner: bounded worker pool with cancellable queued/running jobs, retention, and shell command jobs."""

import os;
import json;
import uuid;
import time;
import signal;
import queue;
import threading;
import functools;
import operator;
import subprocess;

glob MAX_CONCURRENT_JOBS: int = 4,
     MAX_RETAINED_FINISHED: int = 50,
     MAX_JOB_WAIT_SECS: float = 120.0,
     MAX_COMMAND_OUTPUT: int = 64000,
     _JOB_RESULT_PREVIEW: int = 4000,
     _TERMINAL: set[str] = {"done", "failed", "cancelled"},
     _LOCK: any = threading.Lock(),
     _JOBS: dict[str, any] = {},
     _PROGRESS_CAP: int = 200,
     _FEED_CAP: int = 200,
     _STATE: dict[str, any] = {"queue": queue.Queue()},
     _PARENT_INBOX: dict[any, str] = {},
     _FEED: list[tuple[str, str, str]] = [],
     _WORKERS: list[any] = [];

obj Job {
    has id: str,
        label: str,
        work: any,
        cancel: any,
        status: str = "queued",
        result: str = "",
        error: str = "",
        created: float = 0.0,
        started: float = 0.0,
        finished: float = 0.0,
        done: any = None,
        accepts_messages: bool = False,
        lifecycle: any = None,
        inbox: list[str] = [],
        progress: str = "";
}

def _new_job_id -> str;
def _job_view(job: Job, full: bool = False) -> dict[str, any];
def _finish(job: Job, status: str, result: str = "", error: str = "");
def _prune_finished;
def _ensure_workers;
def _worker_loop(jobs_queue: any);
def _run_job(job: Job);
def submit_job(label: str, work: any, accepts_messages: bool = False, lifecycle: any = None) -> str;
def job_status(job_id: str) -> str;
def wait_job(job_id: str, timeout_secs: float = 0.0, cancel: TurnCancel | None = None) -> str;
def cancel_job(job_id: str) -> str;
def list_jobs -> str;
def shutdown_jobs;
def _feed(kind: str, job_id: str, text: str);
def send_job_message(job_id: str, text: str, sender: str = "user") -> str;
def take_job_messages(job_id: str) -> str;
def post_to_parent(job_id: str, text: str) -> str;
def take_parent_messages -> str;
def has_parent_messages -> bool;
def job_progress(job_id: str, text: str) -> str;
def take_job_events -> list[tuple[str, str, str]];
def jobs_summary -> str;
def jobs_chip -> str;
def steer_with_jobs(base: any) -> any;
def _kill_group(proc: any);
def _drain_output(stream: any, chunks: list[bytes], state: dict[str, int]);
def _run_command(cmd: str, timeout_secs: int, cancel: any, cwd: str | None = None) -> str;
def submit_command(cmd: str, timeout_secs: int = 120) -> str;
