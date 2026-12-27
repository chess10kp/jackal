impl _new_job_id -> str {
    job_id = "job-" + uuid.uuid4().hex[:8];
    while job_id in _JOBS or job_id in _PARENT_INBOX {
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
    if job.progress {
        view["progress"] = job.progress;
    }
    if job.inbox {
        view["pending_messages"] = len(job.inbox);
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
        if job.lifecycle is not None {
            job.lifecycle(job.id, status, result, error, False);
        }
        if job.accepts_messages and job.id in _JOBS {
            preview = error or result;
            if len(preview) > _JOB_RESULT_PREVIEW {
                preview = preview[:_JOB_RESULT_PREVIEW] + "\n...[truncated; use job wait for the full result]";
            }
            _PARENT_INBOX[job.id] = f"[{job.id} {status}] {job.label}\n{preview}";
        }
        if job.id in _JOBS {
            _feed("finished", job.id, status);
            _prune_finished();
        }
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
        _WORKERS.append(start_session_thread(_worker_loop, (_STATE["queue"], ), "jackal-job"));
    }
}

impl _worker_loop(jobs_queue: any) {
    while True {
        with released() {
            job = jobs_queue.get();
        }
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

impl submit_job(label: str, work: any, accepts_messages: bool = False, lifecycle: any = None) -> str {
    if not callable(work) {
        raise TypeError("submit_job: work must be callable");
    }
    with _LOCK {
        job_id = _new_job_id();
        job = Job(
            id=job_id,
            label=label,
            work=work,
            cancel=TurnCancel(
                turn_id=job_id,
                steer=functools.partial(take_job_messages, job_id) if accepts_messages else None
            ),
            created=time.time(),
            done=session_event(),
            accepts_messages=accepts_messages,
            lifecycle=lifecycle,
            inbox=[]
        );
        if lifecycle is not None {
            lifecycle(job_id, "queued", "", "", False);
        }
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
            return agent_job_view(job_id, False);
        }
        return json.dumps(_job_view(job));
    }
}

impl wait_job(job_id: str, timeout_secs: float = 0.0, cancel: TurnCancel | None = None) -> str {
    with _LOCK {
        job = _JOBS.get(job_id);
    }
    if cancel is not None and cancel.cancelled {
        return json.dumps({"id": job_id, "error": "wait cancelled"});
    }
    if job is None {
        with _LOCK {
            saved = agent_job_view(job_id, True);
            if json.loads(saved).get("status") in _TERMINAL {
                _PARENT_INBOX.pop(job_id, None);
            }
            return saved;
        }
    }
    budget = min(timeout_secs, MAX_JOB_WAIT_SECS) if timeout_secs > 0 else MAX_JOB_WAIT_SECS;
    deadline = time.monotonic() + budget;
    while not job.done.is_set() {
        remaining = deadline - time.monotonic();
        if remaining <= 0 or (cancel is not None and cancel.cancelled) {
            break;
        }
        job.done.wait(min(remaining, 0.05) if cancel is not None else remaining);
    }
    with _LOCK {
        if cancel is not None and cancel.cancelled {
            return json.dumps({"id": job_id, "error": "wait cancelled"});
        }
        if job.status not in _TERMINAL {
            view = _job_view(job);
            view["timed_out"] = True;
            return json.dumps(view);
        }
        if job.lifecycle is not None {
            job.lifecycle(job.id, job.status, job.result, job.error, True);
        }
        _PARENT_INBOX.pop(job.id, None);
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
        jobs = sorted([v for v in _JOBS.values()], key=operator.attrgetter("created"));
        return json.dumps([_job_view(j) for j in jobs]);
    }
}

impl shutdown_jobs {
    with _LOCK {
        pending = [v for v in _JOBS.values()];
        old_queue = _STATE["queue"];
        workers = list(_WORKERS);
        _STATE["queue"] = queue.Queue();
        _WORKERS.clear();
        _JOBS.clear();
        _PARENT_INBOX.clear();
        _FEED.clear();
        for job in pending {
            job.cancel.reason = "shutdown";
            job.cancel.cancelled = True;
            if job.status == "queued" {
                job.status = "cancelled";
                job.error = "cancelled: shutdown";
                job.finished = time.time();
                if job.lifecycle is not None {
                    job.lifecycle(job.id, job.status, job.result, job.error, False);
                }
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
        join_thread(t, max(0.0, deadline - time.monotonic()));
    }
}

impl _kill_group(proc: any) {
    try {
        os.killpg(proc.pid, signal.SIGTERM);
    } except OSError {}
    try {
        with released() {
            proc.wait(timeout=2);
        }
        return;
    } except subprocess.TimeoutExpired {}
    try {
        os.killpg(proc.pid, signal.SIGKILL);
    } except OSError {}
    try {
        with released() {
            proc.wait(timeout=2);
        }
    } except subprocess.TimeoutExpired {}
}

impl _run_command(cmd: str, timeout_secs: int, cancel: any, cwd: str | None = None) -> str {
    proc = subprocess.Popen(
        cmd,
        shell=True,
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
        env=_jac_child_env()
    );
    chunks: list[bytes] = [];
    state: dict[str, int] = {"size": 0, "dropped": 0};
    reader = start_session_thread(_drain_output, (proc.stdout, chunks, state), "jackal-output");
    deadline = time.monotonic() + timeout_secs if timeout_secs > 0 else None;
    outcome = "";
    while proc.poll() is None {
        if cancel is not None and cancel.cancelled {
            outcome = "cancelled";
            _kill_group(proc);
            break;
        }
        if deadline is not None and time.monotonic() >= deadline {
            outcome = "timeout";
            _kill_group(proc);
            break;
        }
        pause(0.05);
    }
    try {
        os.killpg(proc.pid, signal.SIGKILL);
    } except OSError {}
    join_thread(reader, 2.0);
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
        with released() {
            data = stream.read1(65536);
        }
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

impl _feed(kind: str, job_id: str, text: str) {
    _FEED.append((kind, job_id, text));
    while len(_FEED) > _FEED_CAP {
        _FEED.pop(0);
    }
}

impl send_job_message(job_id: str, text: str, sender: str = "user") -> str {
    body = text.strip();
    if not body {
        return "ERROR: message text is required";
    }
    with _LOCK {
        job = _JOBS.get(job_id);
        if job is None {
            return f"ERROR: unknown job {job_id}";
        }
        if not job.accepts_messages {
            return f"ERROR: {job_id} does not accept messages";
        }
        if job.status in _TERMINAL {
            return f"ERROR: {job_id} already {job.status}";
        }
        job.inbox.append(body if sender == "user" else f"[message from {sender}] {body}");
        pending = len(job.inbox);
        _feed("message", job_id, f"{sender} → {job_id}: {body}");
    }
    return f"queued message for {job_id} ({pending} pending)";
}

impl take_job_messages(job_id: str) -> str {
    with _LOCK {
        job = _JOBS.get(job_id);
        if job is None or not job.inbox {
            return "";
        }
        texts = list(job.inbox);
        job.inbox.clear();
    }
    return "\n\n".join(texts);
}

impl post_to_parent(job_id: str, text: str) -> str {
    body = text.strip();
    if not body {
        return "ERROR: message text is required";
    }
    with _LOCK {
        job = _JOBS.get(job_id);
        if job is None {
            return f"ERROR: unknown job {job_id}";
        }
        label = job.label;
        _PARENT_INBOX[object()] = f"[{job_id} {label}] {body}";
        _feed("reply", job_id, body);
    }
    return "sent to parent";
}

impl take_parent_messages -> str {
    with _LOCK {
        text = "\n\n".join(_PARENT_INBOX.values());
        _PARENT_INBOX.clear();
    }
    return text;
}

impl has_parent_messages -> bool {
    with _LOCK {
        return bool(_PARENT_INBOX);
    }
}

impl job_progress(job_id: str, text: str) -> str {
    line = " ".join(text.split())[:_PROGRESS_CAP];
    if not line {
        return "ERROR: progress text is required";
    }
    with _LOCK {
        job = _JOBS.get(job_id);
        if job is None or job.status in _TERMINAL {
            return f"ERROR: {job_id} is not active";
        }
        job.progress = line;
        _feed("progress", job_id, line);
    }
    return "progress recorded";
}

impl take_job_events -> list[tuple[str, str, str]] {
    with _LOCK {
        events = list(_FEED);
        _FEED.clear();
    }
    return events;
}

impl jobs_summary -> str {
    with _LOCK {
        jobs = sorted([v for v in _JOBS.values()], key=operator.attrgetter("created"));
        if not jobs {
            return "no background jobs";
        }
        now = time.time();
        lines: list[str] = [];
        for j in jobs {
            secs = int((j.finished or now) - j.started) if j.started else 0;
            line = f"{j.id}  {j.status.ljust(9)} {str(secs).rjust(4)}s  {j.label}";
            if j.progress and j.status not in _TERMINAL {
                line += f"\n    ↳ {j.progress}";
            }
            if j.inbox {
                line += f"\n    ✉ {len(j.inbox)} pending";
            }
            if j.error {
                line += f"\n    ! {j.error.splitlines()[0][:120]}";
            }
            lines.append(line);
        }
    }
    return "\n".join(lines);
}

impl jobs_chip -> str {
    with _LOCK {
        active = [j for j in _JOBS.values() if j.status not in _TERMINAL];
        if not active {
            return "";
        }
        latest = max(active, key=operator.attrgetter("created"));
    }
    chip = f"{len(active)} job{'' if len(active) == 1 else 's'}";
    if latest.progress {
        chip += f" • {latest.id}: {latest.progress[:40]}";
    }
    return chip;
}

impl steer_with_jobs(base: any) -> any {
    def steer -> str {
        parts = [str(base() if base is not None else ""), take_parent_messages()];
        return "\n\n".join([p for p in parts if p]);
    }
    return steer;
}
