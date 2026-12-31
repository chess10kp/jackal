impl start_fusion(cwd: str, count: int, gate: str, task: str) -> str {
    if count < 2 or count > 4 or not gate.strip() or not task.strip() {
        return _FUSION_USAGE;
    }
    directory = os.path.realpath(cwd);
    try {
        base = fusion_base(directory);
    } except ValueError as exc {
        return f"ERROR: cannot snapshot fusion base: {exc}";
    }
    run = _Fusion(id="fuse-" + uuid.uuid4().hex[:12], cwd=directory, base=base, gate=gate, task=task.strip(), rows=[]);
    for number in range(1, count + 1) {
        row: dict[str, any] = {
            "status": "queued", "job": "", "workspace": "", "passed": False,
            "patch": b"", "detail": "", "cancelling": False
        };
        run.rows.append(row);
        try {
            _submit_candidate(run, row, number);
        } except (ValueError, OSError, RuntimeError) as exc {
            row["status"] = "failed";
            row["detail"] = str(exc);
        }
    }
    with _FUSION_LOCK {
        _FUSIONS[run.id] = run;
    }
    return f"Fusion {run.id}: {count} candidates. Use /fuse status {run.id} to review results. Nothing is applied automatically.";
}

impl _submit_candidate(run: _Fusion, row: dict[str, any], number: int) {
    prep: any = _prepare_subagent(session_agent_context(), {"task": run.task, "worktree": True});
    if isinstance(prep, str) {
        raise ValueError(prep);
    }
    prep["cwd"] = run.cwd;
    def work(cancel: any) -> str {
        with _FUSION_LOCK {
            row["status"] = "running";
        }
        if cancel.cancelled {
            return "cancelled";
        }
        workspace = create_candidate(run.cwd, run.base);
        prep["workspace"] = workspace;
        with _FUSION_LOCK {
            row["workspace"] = workspace;
        }
        if cancel.cancelled {
            return "cancelled";
        }
        answer = _run_subagent(prep, cancel);
        if cancel.cancelled {
            return "cancelled";
        }
        if answer.startswith("ERROR:") {
            raise RuntimeError(answer);
        }
        return _check_candidate(run, row, workspace, cancel);
    }
    def lifecycle(job_id: str, status: str, result: str, error: str, collected: bool) {
        if collected {
            return;
        }
        with _FUSION_LOCK {
            row["job"] = job_id;
            row["status"] = status;
            row["detail"] = error or result;
            if row["cancelling"] {
                row["status"] = "cancelled";
                row["detail"] = error or "cancelled";
            }
            if row["status"] != "done" {
                row["passed"] = False;
            }
        }
    }
    submit_job(f"{run.id} candidate {number}: {run.task[:60]}", work, False, lifecycle);
}

impl _check_candidate(run: _Fusion, row: dict[str, any], workspace: str, cancel: any) -> str {
    patch = candidate_patch(run.cwd, workspace, run.base);
    if not patch {
        return "no changes to verify";
    }
    with _FUSION_LOCK {
        row["patch"] = patch;
        row["detail"] = "verifying";
    }
    if cancel.cancelled {
        return "cancelled";
    }
    verdict = verify_candidate(workspace, run.gate, cancel);
    if cancel.cancelled {
        return "cancelled";
    }
    detail = str(verdict["detail"]);
    if candidate_patch(run.cwd, workspace, run.base) != patch {
        return "verification changed the patch; rejected. " + detail;
    }
    with _FUSION_LOCK {
        row["passed"] = verdict["passed"];
    }
    return detail;
}

impl _fusion_summary(run: _Fusion, rows: list[dict[str, any]]) -> str {
    state = "no verified candidate";
    for row in rows {
        if row["status"] in ("queued", "running") {
            state = "in progress";
            break;
        }
    }
    if state != "in progress" {
        winner = select_candidate(rows);
        if winner >= 0 {
            state = f"winner: candidate {winner + 1}";
        }
    }
    return f"{run.id}  {state}  {run.task[:80]}";
}

impl _fusion_action(run: _Fusion, action: str, index: int) -> str {
    if action == "cancel" {
        jobs: list[str] = [];
        with _FUSION_LOCK {
            for i in range(len(run.rows)) {
                row = run.rows[i];
                if (index < 0 or i == index) and row["status"] in ("queued", "running") {
                    row["cancelling"] = True;
                    jobs.append(str(row["job"]));
                }
            }
        }
        for job_id in jobs {
            cancel_job(job_id);
        }
        return f"{run.id}: cancellation requested for {len(jobs)} candidate(s).";
    }
    with _FUSION_LOCK {
        rows: list[dict[str, any]] = [dict(r) for r in run.rows];
    }
    if action == "status" {
        lines: list[str] = [_fusion_summary(run, rows), "Check: " + run.gate];
        for i in range(len(rows)) {
            if index >= 0 and index != i {
                continue;
            }
            row = rows[i];
            state = str(row["status"]);
            if state == "done" {
                state += " (passed)" if row["passed"] else " (rejected)";
            } elif state != "cancelled" and row["cancelling"] {
                state = "cancelling";
            }
            lines.append(f"{i + 1}. {state}  " + str(row["job"]) + "  " + str(row["workspace"]));
            if row["detail"] {
                lines.append("   " + str(row["detail"]));
            }
        }
        return "\n".join(lines);
    }
    if index < 0 {
        index = select_candidate(rows);
        if index < 0 {
            return f"ERROR: no verified winner. Use /fuse status {run.id} for details.";
        }
    }
    row = rows[index];
    patch: bytes = row["patch"];
    if action == "diff" {
        if not patch {
            return f"No stored patch for candidate {index + 1}. " + str(row["detail"]);
        }
        return patch.decode("utf-8", "replace");
    }
    if row["status"] != "done" or not row["passed"] or not patch {
        return f"ERROR: candidate {index + 1} is not verified. " + str(row["detail"]);
    }
    try {
        return apply_candidate(run.cwd, run.base, patch);
    } except ValueError as exc {
        return f"ERROR: cannot apply candidate {index + 1}: {exc}";
    }
}

impl fusion_command(cwd: str, command: str) -> str {
    parts = command.split(None, 2);
    if not parts or parts[0] != "/fuse" {
        return _FUSION_USAGE;
    }
    directory = os.path.realpath(cwd);
    if len(parts) == 1 {
        with _FUSION_LOCK {
            lines = [_fusion_summary(run, run.rows) for run in _FUSIONS.values() if run.cwd == directory];
        }
        return "\n".join(lines) if lines else "No fusions in this directory.\n" + _FUSION_USAGE;
    }
    action = parts[1];
    if len(parts) != 3 {
        return _FUSION_USAGE;
    }
    if action in ("2", "3", "4") {
        quoted = re.match(r'^("(?:[^"\\]|\\.)*"|\'[^\']*\')\s+', parts[2]);
        if not quoted {
            return _FUSION_USAGE;
        }
        gate = shlex.split(quoted.group(1))[0];
        return start_fusion(directory, int(action), gate, parts[2][quoted.end():]);
    }
    args = parts[2].split();
    if action not in ("status", "diff", "apply", "cancel") or len(args) not in (1, 2) {
        return _FUSION_USAGE;
    }
    with _FUSION_LOCK {
        run = _FUSIONS.get(args[0]);
    }
    if run is None or run.cwd != directory {
        return "ERROR: unknown fusion " + args[0];
    }
    index = -1;
    if len(args) == 2 {
        if args[1] not in ("1", "2", "3", "4") or int(args[1]) > len(run.rows) {
            return f"ERROR: candidate must be 1..{len(run.rows)}";
        }
        index = int(args[1]) - 1;
    }
    return _fusion_action(run, action, index);
}
