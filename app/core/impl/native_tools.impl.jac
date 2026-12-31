impl _with_diagnostics(handler: any, batch: bool) -> any {
    def checked(args: dict[str, any]) -> str {
        result = str(handler(args));
        if result.startswith("ERROR:") or result == "No changes" {
            return result;
        }
        files: any = args.get("files", []) if batch else [args];
        for item in files {
            path = str(item.get("path", ""));
            if path and os.path.isfile(path) {
                try {
                    diagnostics = diagnostics_for_edit(path);
                    if diagnostics {
                        result += "\n" + diagnostics;
                    }
                } except Exception as exc {
                    result += "\nDiagnostics unavailable for " + path + ": " + str(exc);
                }
            }
        }
        return result;
    }
    return checked;
}

impl _background_command(ctx: AgentContext, args: dict[str, any]) -> str {
    cmd = str(args.get("cmd", ""));
    if not cmd.strip() {
        return "ERROR: cmd is required";
    }
    current: AgentContext = resolve_context(ctx);
    return submit_command(cmd, int(args.get("timeout_secs", 120)), context_cwd(current), context_owner(current));
}

impl _job_action(ctx: AgentContext, args: dict[str, any]) -> str {
    action = str(args.get("action", "list"));
    if action == "list" {
        return list_jobs(ctx);
    }
    job_id = str(args.get("job_id", "")).strip();
    if not job_id {
        return "ERROR: job_id is required";
    }
    if action == "wait" {
        timeout = args.get("timeout_secs", MAX_JOB_WAIT_SECS);
        if not isinstance(timeout, (int, float)) or isinstance(timeout, bool) or not timeout > 0 {
            return "ERROR: timeout_secs must be a positive number";
        }
        return wait_job(job_id, timeout, resolve_context(ctx).active_cancel, ctx);
    }
    if action == "send" {
        return send_job_message(job_id, str(args.get("message", "")), "parent", ctx);
    }
    if action == "status" {
        return job_status(job_id, ctx);
    }
    if action == "cancel" {
        return cancel_job(job_id, ctx);
    }
    return "ERROR: unknown job action " + action;
}

impl native_tools(ctx: AgentContext) -> ToolRegistry {
    reg = default_registry();
    ctx.registry = reg;
    register_agent_tools(reg, ctx);
    for mutation in ("write_file", "edit_file", "edit_lines", "jac_format") {
        tool = get_tool(reg, mutation);
        if tool is not None and tool.handler is not None {
            tool.handler = _with_diagnostics(tool.handler, mutation == "edit_lines");
        }
    }
    register_native(
        reg, "lsp",
        "Query the project's language server for diagnostics, symbols, hover, definition, implementation or references; rename a symbol across files. Line and character are 1-based.",
        lsp_parameters(), lsp_tool,
    );
    register_native(
        reg, "git_commit",
        "Preview selected Git paths or numbered hunks. Apply only the requested changes with the preview token and a commit message, preserving unrelated changes.",
        commit_parameters(), commit_tool,
    );
    register_native(
        reg, "background_command",
        "Start a shell command in the background. Use job to collect its output before ending the session.",
        {"type": "object", "properties": {
            "cmd": {"type": "string"},
            "timeout_secs": {"type": "integer", "minimum": 1},
        }, "required": ["cmd"]},
        functools.partial(_background_command, ctx),
    );
    register_native(
        reg, "job",
        f"List jobs, check status, wait for output, cancel, or send a message to a running subagent. Supply job_id except for list. Wait returns current status after timeout_secs (default and cap {MAX_JOB_WAIT_SECS}s) without stopping the job.",
        {"type": "object", "properties": {
            "action": {"type": "string", "enum": ["list", "status", "wait", "cancel", "send"]},
            "message": {"type": "string"},
            "job_id": {"type": "string"},
            "timeout_secs": {"type": "number", "exclusiveMinimum": 0},
        }, "required": ["action"]},
        functools.partial(_job_action, ctx),
    );
    return reg;
}
