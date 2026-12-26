import tempfile;
import shutil;
import os;
import time;
import from .jobs { submit_job, shutdown_jobs, take_parent_messages, take_job_messages, jobs_summary }
import from .registry { create_registry, register_native, get_tool }
import from .skills { reload_skills }

def _noop(args: dict[str, any]) -> str {
    return "";
}

test "task tools round-trip through the board" {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-agent-tools-");
    saved = plugins.cwd;
    plugins.cwd = tmp_dir;
    try {
        assert _create_task_tool({"title": ""}).startswith("ERROR");
        out = _create_task_tool({"title": "write tests"});
        assert out.startswith("created [");
        tid = out[len("created ["):out.index("]")];
        board = _update_task_tool({"id": tid, "status": "in_progress"});
        assert "1 in progress" in board;
        assert _update_task_tool({"id": tid, "status": "bogus"}).startswith("ERROR");
        assert _update_task_tool({"id": "nope"}).startswith("ERROR");
        assert "write tests" in _list_tasks_tool({});
        assert _delete_task_tool({"id": tid}).startswith("deleted");
        assert _delete_task_tool({"id": tid}).startswith("ERROR");
    } finally {
        plugins.cwd = saved;
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "subagent tool names map legacy aliases and exclude recursion" {
    reg = create_registry();
    for n in ["read_file", "run_command", "grep", "subagent", "compact_context", "job", "background_command"] {
        register_native(reg, n, "", {}, _noop);
    }
    assert subagent_tool_names(reg, None) == ["grep", "read_file", "run_command"];
    assert subagent_tool_names(reg, ["read", "bash"]) == ["read_file", "run_command"];
    assert subagent_tool_names(reg, ["grep"]) == ["grep"];
    assert subagent_tool_names(reg, ["nonexistent"]) == [];
    assert subagent_tool_names(reg, []) == [];
    assert subagent_tool_names(reg, ["job", "subagent", "mcp:grep"]) == ["grep"];
}

test "subagent tool validates its arguments" {
    assert _subagent_tool({"task": ""}).startswith("ERROR");
    assert "unknown subagent" in _subagent_tool({"agent": "no-such-agent-xyz", "task": "x"});
}

test "explicit subagent tool filter matching nothing fails closed" {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-agent-tools-");
    saved_cwd = plugins.cwd;
    saved_reg = plugins.reg;
    try {
        agents_dir = os.path.join(tmp_dir, "subagents");
        os.makedirs(agents_dir);
        with open(os.path.join(agents_dir, "ghost.md"), "w", encoding="utf-8") as f {
            f.write("---\nname: ghost\ndescription: d\ntools: nonexistent\n---\nbody\n");
        }
        plugins.cwd = tmp_dir;
        reg = create_registry();
        register_native(reg, "read_file", "", {}, _noop);
        plugins.reg = reg;
        assert get_subagent(tmp_dir, "ghost") is not None;
        out = _subagent_tool({"agent": "ghost", "task": "x", "background": True});
        assert out.startswith("ERROR") and "allows no available tools" in out, out;
    } finally {
        plugins.cwd = saved_cwd;
        plugins.reg = saved_reg;
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "agent tool specs register on a registry" {
    reg = create_registry();
    register_agent_tools(reg);
    assert "subagent" in reg.tools;
    assert "background" in reg.tools["subagent"].parameters["properties"];
    for n in ["list_tasks", "create_task", "update_task", "delete_task"] {
        assert n not in reg.tools;
    }
}

test "skill tool spec is registered with name and file parameters" {
    reg = create_registry();
    register_agent_tools(reg);
    assert "skill" in reg.tools, str(list(reg.tools.keys()));
    spec = reg.tools["skill"];
    props: any = spec.parameters.get("properties", {});
    assert isinstance(props, dict), str(props);
    assert "name" in props, str(props);
    assert "file" in props, str(props);
    required: any = spec.parameters.get("required", []);
    assert required == ["name"], str(required);
}

test "skill tool reads a skill body and its reference files" {
    tmp = tempfile.mkdtemp();
    old: any = os.environ.get("JACKAL_ROOT");
    try {
        skill_dir: str = os.path.join(tmp, "agent", "skills", "demo-skill");
        os.makedirs(os.path.join(skill_dir, "references"));
        with open(os.path.join(skill_dir, "SKILL.md"), "w", encoding="utf-8") as f {
            f.write("---\nname: demo-skill\ndescription: A demo skill.\n---\n\nStep one.\n");
        }
        with open(os.path.join(skill_dir, "references", "api.md"), "w", encoding="utf-8") as f2 {
            f2.write("api details");
        }
        os.environ["JACKAL_ROOT"] = tmp;
        loaded = reload_skills();
        names: list[str] = [];
        for s in loaded {
            names.append(str(s.get("name", "")));
        }
        assert "demo-skill" in names, str(names);

        body: str = _skill_tool({"name": "demo-skill"});
        assert body.startswith('<skill name="demo-skill"'), body;
        assert "Step one." in body, body;
        assert "References are relative to" in body, body;
        assert "references/" in body, body;
        assert body.rstrip().endswith("</skill>"), body;

        ref: str = _skill_tool({"name": "demo-skill", "file": "references/api.md"});
        assert ref == "api details", ref;

        escape: str = _skill_tool({"name": "demo-skill", "file": "../../etc/passwd"});
        assert "outside the skill directory" in escape, escape;

        unknown: str = _skill_tool({"name": "nope-xyz"});
        assert unknown.startswith("! skill: no skill named"), unknown;
        assert "demo-skill" in unknown, unknown;

        blank: str = _skill_tool({});
        assert "name is required" in blank, blank;
    } finally {
        if old is None {
            os.environ.pop("JACKAL_ROOT", None);
        } else {
            os.environ["JACKAL_ROOT"] = str(old);
        }
        reload_skills();
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "child messaging tools route to parent and peers but not self" {
    shutdown_jobs();
    def hold(cancel: any) -> str {
        while not cancel.cancelled {
            time.sleep(0.01);
        }
        return "";
    }
    me = submit_job("me", hold, True);
    peer = submit_job("peer", hold, True);
    reg = create_registry();
    _child_message_tools(reg, me);
    send = get_tool(reg, "send_message").handler;
    progress = get_tool(reg, "report_progress").handler;
    assert send({"text": "hi parent"}) == "sent to parent";
    assert "[" + me + " me] hi parent" in take_parent_messages();
    assert send({"to": me, "text": "x"}).startswith("ERROR");
    assert send({"to": peer, "text": "sync"}).startswith("queued");
    assert take_job_messages(peer) == "[message from " + me + "] sync";
    assert progress({"text": "halfway"}) == "progress recorded";
    assert "halfway" in jobs_summary();
    shutdown_jobs();
}
