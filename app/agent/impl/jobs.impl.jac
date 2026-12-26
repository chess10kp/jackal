impl _new_job_id -> str {
    job_id = "job-" + uuid.uuid4().hex[:8];
    while job_id in _JOBS {
        job_id = "job-" + uuid.uuid4().hex[:8];
    }
    return job_id;
}

impl _job_view(job: Job, full: bool = False) -> dict[str, any] {
    view: dict[str, any] = {"id": job.id, "label": job.label, "status": job.status};
    end = job.finished or time.time();
    if job.started {
        view["elapsed_secs"] = round(end - job.started, 2);
    }
    if job.status in _TERMINAL {
        text = job.result;
        if not full and len(text) > _JOB_RESULT_PREVIEW {
            text = text[:_JOB_RESULT_PREVIEW] + "\n...[truncated]";
        }
        view["result"] = text;
        if job.error {
            view["error"] = job.error;
        }
    }
    return view;
}

impl _finish(job: Job, status: str, result: str = "", error: str = "") {
    with _LOCK {
        if job.status in _TERMINAL {
            return;
        }
        job.status = status;
        job.result = result;
        job.error = error;
        job.finished = time.time();
        _prune_finished();
    }
    job.done.set();
}

impl _prune_finished {
    finished = [j for j in _JOBS.values() if j.status in _TERMINAL];
    excess = len(finished) - MAX_RETAINED_FINISHED;
    if excess <= 0 {
        return;
    }
    finished.sort(key=operator.attrgetter("finished"));
    for j in finished[:excess] {
        _JOBS.pop(j.id, None);
    }
}

impl _ensure_workers {
    alive = [t for t in _WORKERS if t.is_alive()];
    _WORKERS.clear();
    _WORKERS.extend(alive);
    while len(_WORKERS) < MAX_CONCURRENT_JOBS {
        t = threading.Thread(
            target=_worker_loop, args=(_STATE["queue"], ), daemon=True, name="jackal-job"
        );
        t.start();
        _WORKERS.append(t);
    }
}

impl _worker_loop(jobs_queue: any) {
    while True {
        job = jobs_queue.get();
        if job is None {
            return;
        }
        _run_job(job);
    }
}

impl _run_job(job: Job) {
    with _LOCK {
        if job.status != "queued" or job.cancel.cancelled {
            return;
        }
        job.status = "running";
        job.started = time.time();
    }
    try {
        out = job.work(job.cancel);
        text = "" if out is None else str(out);
        if job.cancel.cancelled {
            _finish(job, "cancelled", text, "cancelled: " + job.cancel.reason);
        } else {
            _finish(job, "done", text);
        }
    } except BaseException as exc {
        status = "cancelled" if job.cancel.cancelled else "failed";
        _finish(job, status, "", f"{type(exc).__name__}: {exc}");
    }
}

impl submit_job(label: str, work: any) -> str {
    if not callable(work) {
        raise TypeError("submit_job: work must be callable");
    }
    with _LOCK {
        job_id = _new_job_id();
        job = Job(
            id=job_id,
            label=label,
            work=work,
            cancel=TurnCancel(turn_id=job_id),
            created=time.time(),
            done=threading.Event()
        );
        _JOBS[job_id] = job;
        _ensure_workers();
        _STATE["queue"].put(job);
    }
    return job_id;
}

impl job_status(job_id: str) -> str {
    with _LOCK {
        job = _JOBS.get(job_id);
        if job is None {
            return json.dumps({"id": job_id, "error": "unknown job"});
        }
        return json.dumps(_job_view(job));
    }
}

impl wait_job(job_id: str, timeout_secs: float = 0.0) -> str {
    with _LOCK {
        job = _JOBS.get(job_id);
    }
    if job is None {
        return json.dumps({"id": job_id, "error": "unknown job"});
    }
    job.done.wait(timeout_secs if timeout_secs > 0 else None);
    with _LOCK {
        return json.dumps(_job_view(job, full=True));
    }
}

impl cancel_job(job_id: str) -> str {
    queued_job: Job | None = None;
    with _LOCK {
        job = _JOBS.get(job_id);
        if job is None {
            return json.dumps({"id": job_id, "error": "unknown job"});
        }
        if job.status in _TERMINAL {
            return json.dumps(_job_view(job));
        }
        job.cancel.cancelled = True;
        if job.status == "queued" {
            queued_job = job;
        }
    }
    if queued_job is not None {
        _finish(queued_job, "cancelled", "", "cancelled before start");
    }
    return job_status(job_id);
}

impl list_jobs -> str {
    with _LOCK {
        jobs = sorted(_JOBS.values(), key=operator.attrgetter("created"));
        return json.dumps([_job_view(j) for j in jobs]);
    }
}

impl shutdown_jobs {
    with _LOCK {
        pending = list(_JOBS.values());
        old_queue = _STATE["queue"];
        workers = list(_WORKERS);
        _STATE["queue"] = queue.Queue();
        _WORKERS.clear();
        _JOBS.clear();
        for job in pending {
            job.cancel.reason = "shutdown";
            job.cancel.cancelled = True;
            if job.status == "queued" {
                job.status = "cancelled";
                job.error = "cancelled: shutdown";
                job.finished = time.time();
            }
        }
    }
    for job in pending {
        if job.status == "cancelled" {
            job.done.set();
        }
    }
    for _ in workers {
        old_queue.put(None);
    }
    deadline = time.monotonic() + 6;
    for t in workers {
        t.join(max(0.0, deadline - time.monotonic()));
    }
}

impl _kill_group(proc: any) {
    try {
        os.killpg(proc.pid, signal.SIGTERM);
    } except OSError {}
    try {
        proc.wait(timeout=2);
        return;
    } except subprocess.TimeoutExpired {}
    try {
        os.killpg(proc.pid, signal.SIGKILL);
    } except OSError {}
    try {
        proc.wait(timeout=2);
    } except subprocess.TimeoutExpired {}
}

impl _run_command(cmd: str, timeout_secs: int, cancel: any) -> str {
    proc = subprocess.Popen(
        cmd,
        shell=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
        env=_jac_child_env()
    );
    chunks: list[bytes] = [];
    state: dict[str, int] = {"size": 0, "dropped": 0};
    reader = threading.Thread(
        target=_drain_output, args=(proc.stdout, chunks, state), daemon=True
    );
    reader.start();
    deadline = time.monotonic() + timeout_secs if timeout_secs > 0 else None;
    outcome = "";
    while proc.poll() is None {
        if cancel.cancelled {
            outcome = "cancelled";
            _kill_group(proc);
            break;
        }
        if deadline is not None and time.monotonic() >= deadline {
            outcome = "timeout";
            _kill_group(proc);
            break;
        }
        time.sleep(0.05);
    }
    try {
        os.killpg(proc.pid, signal.SIGKILL);
    } except OSError {}
    reader.join(2);
    proc.stdout.close();
    text = b"".join(chunks).decode("utf-8", "replace");
    if state["dropped"] {
        text += f"\n...[output truncated, {state['dropped']} bytes dropped]";
    }
    if outcome == "timeout" {
        raise TimeoutError(f"command timed out after {timeout_secs}s\n{text}");
    }
    if outcome == "cancelled" {
        return text;
    }
    code = proc.returncode;
    if code != 0 {
        raise RuntimeError(f"exit code {code}\n{text}");
    }
    return text;
}

impl submit_command(cmd: str, timeout_secs: int = 120) -> str {
    label = cmd if len(cmd) <= 80 else cmd[:77] + "...";
    return submit_job(label, functools.partial(_run_command, cmd, timeout_secs));
}

impl _drain_output(stream: any, chunks: list[bytes], state: dict[str, int]) {
    while True {
        data = stream.read1(65536);
        if not data {
            return;
        }
        room = max(0, MAX_COMMAND_OUTPUT - state["size"]);
        if room > 0 {
            chunks.append(data[:room]);
            state["size"] += min(room, len(data));
        }
        state["dropped"] += max(0, len(data) - room);
    }
}
