import shutil;

test "agent history survives interruption without replaying pending tools" {
    cwd = tempfile.mkdtemp(prefix="jackal-resume-");
    before = plugins.cwd;
    sid = plugins.session_id;
    plugins.cwd = cwd;
    plugins.session_id = "sess_123";
    prep: dict[str, any] = {
        "cwd": cwd, "sid": plugins.session_id, "agent": "reader", "task": "inspect",
        "worktree": True, "workspace": "/retained", "label": "reader", "prior": {},
    };
    try {
        agent_enqueue(prep, "job-aa");
        agent_checkpoint(prep, [
            {"role": "system", "content": "private prompt"},
            {"role": "user", "content": "inspect"},
            {"role": "assistant", "content": "", "tool_calls": [
                {"id": "tc1", "function": {"name": "run_command", "arguments": "{}"}},
            ]},
        ]);
        assert "running" in agent_sessions_command("/agents");
        prep["lock"].close();
        assert "interrupted" in agent_sessions_command("/agents");
        prior = agent_resume_record(cwd, plugins.session_id, "job-aa");
        assert prior["messages"][0]["role"] == "user";
        assert prior["messages"][-1]["tool_call_id"] == "tc1";
        assert "outcome unknown" in prior["messages"][-1]["content"];
        prep["prior"] = prior;
        prep["task"] = "continue";
        agent_enqueue(prep, "job-bb");
        plugins.session_id = "sess_456";
        agent_transition(prep, "job-bb", "done", "final", "", False);
        assert "unknown job" in agent_job_view("job-bb", True);
        plugins.session_id = "sess_123";
        assert "uncollected" in agent_sessions_command("/agents");
        assert json.loads(agent_job_view("job-bb", True))["result"] == "final";
        assert "uncollected" not in agent_sessions_command("/agents");
        latest = agent_resume_record(cwd, plugins.session_id, "job-aa");
        assert latest["id"] == "job-bb" and latest["agent"] == "reader";
        assert latest["workspace"] == "/retained";
        assert latest["messages"][-1]["content"] == "continue";
    } finally {
        if "lock" in prep {
            prep["lock"].close();
        }
        plugins.cwd = before;
        plugins.session_id = sid;
        shutil.rmtree(cwd);
    }
}

test "agent snapshots exclude system prompts and redact credentials in tool results" {
    messages = _agent_history([
        {"role": "system", "content": "internal instructions"},
        {"role": "user", "content": "Authorization: Bearer private-token", "api_key": "provider-key"},
        {"role": "assistant", "content": "plain-secret"},
    ]);
    saved = json.dumps(_agent_scrub(messages, ["plain-secret"]));
    assert "internal instructions" not in saved and "provider-key" not in saved;
    assert "plain-secret" not in saved and "private-token" not in saved;
}
