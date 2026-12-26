impl verify_candidate(workspace: str, command: str, cancel: any) -> dict[str, any] {
    if not command.strip() {
        return {"passed": False, "detail": "verification command required"};
    }
    if cancel is not None and cancel.cancelled {
        return {"passed": False, "detail": "verification cancelled"};
    }
    try {
        output = _run_command(command, 120, cancel, cwd=workspace);
    } except (OSError, RuntimeError, ValueError) as exc {
        return {"passed": False, "detail": str(exc)};
    }
    if cancel is not None and cancel.cancelled {
        return {"passed": False, "detail": "verification cancelled"};
    }
    return {"passed": True, "detail": output or "exit code 0"};
}

impl select_candidate(rows: list[dict[str, any]]) -> int {
    votes: dict[bytes, int] = {};
    first: list[int] = [];
    for (i, row) in enumerate(rows) {
        if row["status"] not in ("done", "failed", "cancelled") {
            return -1;
        }
        if row["status"] != "done" or not row["passed"] or not row["patch"] {
            continue;
        }
        patch: bytes = row["patch"];
        if patch not in votes {
            first.append(i);
            votes[patch] = 0;
        }
        votes[patch] += 1;
    }
    winner = -1;
    best_count = 0;
    best_size = 0;
    for idx in first {
        candidate: bytes = rows[idx]["patch"];
        count = votes[candidate];
        if count > best_count or (count == best_count and len(candidate) < best_size) {
            winner = idx;
            best_count = count;
            best_size = len(candidate);
        }
    }
    return winner;
}
