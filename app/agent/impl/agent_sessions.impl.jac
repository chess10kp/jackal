impl _agent_dir(cwd: str, sid: str) -> str {
    if not re.fullmatch(r"[A-Za-z0-9_-]+", sid) {
        raise ValueError("invalid parent session id");
    }
    folder = os.path.join(_sessions_dir(cwd), "agents", sid);
    if os.path.realpath(folder) != os.path.join(os.path.realpath(cwd), ".jackal", "sessions", "agents", sid) {
        raise ValueError("refusing symlinked agent session directory");
    }
    return folder;
}

impl _agent_path(folder: str, job_id: str) -> str {
    if os.path.isdir(folder) and re.fullmatch(r"job-[a-f0-9]+", job_id) {
        for name in os.listdir(folder) {
            if name.endswith("." + job_id + ".json") and re.fullmatch(r"job-[a-f0-9]+\.[0-9]+\.job-[a-f0-9]+\.json", name) {
                return os.path.join(folder, name);
            }
        }
    }
    raise ValueError("unknown agent job: " + job_id);
}

impl _agent_load(path: str) -> dict[str, any] {
    if os.path.islink(path) {
        raise ValueError("invalid agent session path");
    }
    with open(path, "r", encoding="utf-8") as fh {
        record: any = json.load(fh);
    }
    parts = os.path.basename(path).split(".");
    if not isinstance(record, dict) or record.get("agent_id") != parts[0] or record.get("id") != parts[2] or not isinstance(record.get("messages"), list) or not isinstance(record.get("agent"), str) or not isinstance(record.get("worktree"), bool) {
        raise ValueError("invalid agent session");
    }
    for msg in record["messages"] {
        if not isinstance(msg, dict) or msg.get("role") not in ("assistant", "user", "tool") {
            raise ValueError("invalid agent transcript");
        }
    }
    return record;
}

impl _agent_scrub(value: any, secrets: list[str]) -> any {
    if isinstance(value, list) {
        return [_agent_scrub(item, secrets) for item in value];
    }
    if isinstance(value, dict) {
        cleaned: dict[str, any] = {};
        for key in value {
            cleaned[key] = _agent_scrub(value[key], secrets);
        }
        return cleaned;
    }
    if not isinstance(value, str) {
        return value;
    }
    text = str(value);
    for secret in secrets {
        text = text.replace(secret, "[redacted]");
    }
    text = re.sub(r"(?i)(bearer\s+)[^\s\"']+", r"\1[redacted]", text);
    return re.sub(r"(?i)((?:api[_-]?key|access[_-]?token|refresh[_-]?token|password|client_secret)[\"']?\s*[:=]\s*[\"']?)[^\s\"',}]+", r"\1[redacted]", text);
}

impl _agent_save(path: str, record: dict[str, any]) {
    temporary = "";
    secrets: list[str] = [];
    for name in os.environ {
        if re.search(r"(?i)(api_?key|token|password|secret|credential)$", name) and len(os.environ[name]) >= 8 {
            secrets.append(os.environ[name]);
        }
    }
    try {
        with tempfile.NamedTemporaryFile(mode="w", dir=os.path.dirname(path), delete=False, encoding="utf-8") as fh {
            temporary = fh.name;
            json.dump(_agent_scrub(record, secrets), fh, ensure_ascii=False);
        }
        os.replace(temporary, path);
    } finally {
        if temporary and os.path.exists(temporary) {
            os.unlink(temporary);
        }
    }
}

impl _agent_history(messages: list[dict[str, any]]) -> list[dict[str, any]] {
    saved: list[dict[str, any]] = [];
    pending: list[str] = [];
    for msg in messages {
        role = msg.get("role");
        if role not in ("assistant", "user", "tool") {
            continue;
        }
        row: dict[str, any] = {"role": role, "content": msg.get("content", "")};
        if role == "assistant" and msg.get("tool_calls") {
            calls: list[dict[str, any]] = [];
            for call in msg["tool_calls"] {
                func = call["function"];
                calls.append({"type": "function", "id": call["id"], "function": {"name": func["name"], "arguments": func.get("arguments", "{}")}});
                pending.append(call["id"]);
            }
            row["tool_calls"] = calls;
        } elif role == "tool" {
            row["tool_call_id"] = msg["tool_call_id"];
            if msg["tool_call_id"] in pending {
                pending.remove(msg["tool_call_id"]);
            }
        }
        saved.append(row);
    }
    for call_id in pending {
        saved.append({"role": "tool", "tool_call_id": call_id, "content": "Interrupted; outcome unknown. Inspect current state before proceeding; do not replay this call."});
    }
    return saved;
}

impl _agent_latest(folder: str, agent_id: str) -> str {
    names = [n for n in os.listdir(folder) if n.startswith(agent_id + ".") and re.fullmatch(r"job-[a-f0-9]+\.[0-9]+\.job-[a-f0-9]+\.json", n)];
    return os.path.join(folder, max(names));
}

impl _agent_lock(folder: str, agent_id: str) -> any {
    fd = os.open(os.path.join(folder, agent_id + ".lock"), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 384);
    lock = os.fdopen(fd, "a+");
    try {
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB);
    } except OSError {
        lock.close();
        raise;
    }
    return lock;
}

impl _agent_status(folder: str, record: dict[str, any]) -> str {
    status = str(record.get("status", ""));
    if status in ("queued", "running") {
        if _agent_latest(folder, record["agent_id"]) == _agent_path(folder, record["id"]) {
            try {
                _agent_lock(folder, record["agent_id"]).close();
            } except BlockingIOError {
                return status;
            }
        }
        return "interrupted";
    }
    return status;
}

impl agent_resume_record(cwd: str, sid: str, job_id: str) -> dict[str, any] {
    folder = _agent_dir(cwd, sid);
    path = _agent_path(folder, job_id);
    agent_id = os.path.basename(path).split(".")[0];
    latest = _agent_latest(folder, agent_id);
    if job_id != agent_id and path != latest {
        raise ValueError("stale agent job; resume " + agent_id);
    }
    record = _agent_load(latest);
    if _agent_status(folder, record) in ("queued", "running") {
        raise ValueError("agent is active; send it a message instead");
    }
    return record;
}

impl agent_enqueue(prep: dict[str, any], job_id: str) {
    folder = _agent_dir(prep["cwd"], prep["sid"]);
    os.makedirs(folder, mode=448, exist_ok=True);
    prior = prep["prior"];
    agent_id = str(prior.get("agent_id", job_id));
    lock = _agent_lock(folder, agent_id);
    try {
        generation = 1;
        if prior {
            latest = _agent_latest(folder, agent_id);
            if latest != _agent_path(folder, prior["id"]) or _agent_load(latest) != prior {
                raise ValueError("agent changed; resume again");
            }
            generation += int(os.path.basename(latest).split(".")[1]);
        }
        path = os.path.join(folder, agent_id + "." + str(generation).zfill(10) + "." + job_id + ".json");
        if os.path.lexists(path) {
            raise ValueError("agent job id already exists");
        }
        transcript: list[dict[str, any]] = prior.get("messages", []);
        transcript.append({"role": "user", "content": prep["task"]});
        record: dict[str, any] = {
            "id": job_id, "agent_id": agent_id, "agent": prep["agent"], "label": "subagent " + prep["label"],
            "worktree": prep["worktree"], "workspace": prep["workspace"], "messages": transcript,
            "created": time.time(), "status": "queued", "collected": False,
        };
        _agent_save(path, record);
        prep["record"] = record;
        prep["path"] = path;
        prep["lock"] = lock;
    } except (ValueError, OSError, TypeError) {
        lock.close();
        raise;
    }
}

impl agent_checkpoint(prep: dict[str, any], messages: list[dict[str, any]]) {
    record = prep["record"];
    record["status"] = "running";
    record["workspace"] = prep["workspace"];
    record["messages"] = _agent_history(messages);
    _agent_save(prep["path"], record);
}

impl agent_transition(prep: dict[str, any], job_id: str, status: str, result: str, error: str, collected: bool) {
    if status == "queued" {
        agent_enqueue(prep, job_id);
        return;
    }
    if status == "running" {
        return;
    }
    try {
        record = prep["record"];
        record.update({"status": status, "result": result, "error": error, "collected": collected});
        _agent_save(prep["path"], record);
    } except (OSError, ValueError) as exc {
        log_warn("agent_sessions", "Could not persist agent result: " + str(exc));
    } finally {
        prep["lock"].close();
    }
}

impl _agent_folder(ctx: AgentContext | None) -> str {
    if ctx is None {
        raise ValueError("no agent session context");
    }
    current: AgentContext = resolve_context(ctx);
    return _agent_dir(context_cwd(current), current.session_id);
}

impl agent_job_view(ctx: AgentContext | None, job_id: str, full: bool) -> str {
    try {
        folder = _agent_folder(ctx);
        path = _agent_path(folder, job_id);
        record = _agent_load(path);
        status = _agent_status(folder, record);
        view: dict[str, any] = {"id": job_id, "label": record.get("label", ""), "status": status};
        if status not in ("queued", "running", "interrupted") {
            result = str(record.get("result", ""));
            view["result"] = result if full or len(result) <= 4000 else result[:4000] + "\n...[truncated]";
            if record.get("error") {
                view["error"] = record["error"];
            }
            if full and not record.get("collected") {
                record["collected"] = True;
                _agent_save(path, record);
            }
        }
        return json.dumps(view);
    } except (ValueError, OSError) {
        return json.dumps({"id": job_id, "error": "unknown job"});
    }
}

impl agent_sessions_command(ctx: AgentContext, line: str) -> str {
    parts = line.split();
    if parts and parts[0] in ("/agents", "agents") {
        parts = parts[1:];
    }
    if len(parts) > 1 {
        return "Usage: /agents [job-ID]";
    }
    try {
        folder = _agent_folder(ctx);
        if parts {
            record = _agent_load(_agent_path(folder, parts[0]));
            record["status"] = _agent_status(folder, record);
            return json.dumps(record, indent=2, ensure_ascii=False);
        }
        rows: list[str] = [];
        if os.path.isdir(folder) {
            for name in sorted(os.listdir(folder)) {
                if not re.fullmatch(r"job-[a-f0-9]+\.[0-9]+\.job-[a-f0-9]+\.json", name) {
                    continue;
                }
                try {
                    record = _agent_load(os.path.join(folder, name));
                } except (ValueError, OSError) {
                    rows.append(name + " unreadable");
                    continue;
                }
                status = _agent_status(folder, record);
                if not record.get("collected") and status in ("done", "failed", "cancelled") {
                    status += " uncollected";
                }
                rows.append(str(record["id"]) + " [" + status + "] " + str(record.get("label", "")) + " (agent " + str(record["agent_id"]) + ")");
            }
        }
        return "\n".join(rows) if rows else "No background agents in this session.";
    } except (ValueError, OSError) as exc {
        return "ERROR: " + str(exc);
    }
}
