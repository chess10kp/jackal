import os;
import sys;
import json;
import tempfile;
import shutil;
import from .user_settings { read_settings }

def _write_project_cfg(base: str, cfg: dict[str, any]) {
    os.makedirs(os.path.join(base, ".jackal", "sessions"), exist_ok=True);
    fh: any = open(os.path.join(base, ".jackal", "config.json"), "w");
    fh.write(json.dumps(cfg));
    fh.close();
}

test "mcp server specs parse env, cwd, enabled, and timeout" {
    cfg: dict[str, any] = {
        "mcp": {
            "servers": {
                "full": {
                    "command": "uvx",
                    "args": ["some-server"],
                    "env": {"TOKEN": "abc", "N": 3},
                    "cwd": "/tmp/srv",
                    "timeout": 30,
                },
                "off": {"command": "true", "enabled": False},
                "minimal": {"command": ["jac", "mcp"]},
                "bad": {"args": ["no-command"]},
            },
        },
    };
    specs = _mcp_server_specs(cfg);
    names = sorted([k for k in specs]);
    assert names == ["full", "minimal", "off"];
    full: any = specs["full"];
    assert full["cmd"] == ["uvx", "some-server"];
    assert full["env"] == {"TOKEN": "abc", "N": "3"};
    assert full["cwd"] == "/tmp/srv";
    assert full["enabled"] is True;
    assert full["timeout"] == 30.0;
    assert specs["off"]["enabled"] is False;
    minimal: any = specs["minimal"];
    assert minimal["cmd"] == ["jac", "mcp"];
    assert minimal["env"] == {};
    assert minimal["cwd"] == "";
    assert minimal["enabled"] is True;
    assert minimal["timeout"] == -1.0;
    argv = mcp_server_specs(cfg);
    assert argv["full"] == ["uvx", "some-server"];
    assert "off" in argv;
}

test "user-level config merges beneath the project config" {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-mcp-cfg-");
    agent_dir = os.path.join(tmp_dir, "agentdir");
    os.makedirs(agent_dir);
    old_env = os.environ.get("JACKAL_AGENT_DIR", "");
    os.environ["JACKAL_AGENT_DIR"] = agent_dir;
    old_home = os.environ.get("HOME", "");
    os.environ["HOME"] = tmp_dir;
    try {
        fh: any = open(os.path.join(agent_dir, "config.json"), "w");
        fh.write(
            json.dumps({
                "mcp": {
                    "servers": {
                        "useronly": {"command": "user-cmd"},
                        "shared": {"command": "user-shared", "env": {"U": "1"}},
                    },
                },
            }),
        );
        fh.close();
        proj = os.path.join(tmp_dir, "proj");
        _write_project_cfg(
            proj,
            {
                "mcp": {
                    "servers": {
                        "shared": {"command": "proj-shared", "cwd": "/w"},
                        "projonly": {"command": "proj-cmd"},
                    },
                },
            },
        );
        eff = mcp_config(proj);
        servers: any = eff["mcp"]["servers"];
        snames = sorted([k for k in servers]);
        assert snames == ["projonly", "shared", "useronly"];
        assert servers["shared"]["command"] == "proj-shared";
        assert servers["shared"].get("cwd") == "/w";
        assert servers["useronly"]["command"] == "user-cmd";
        assert servers["projonly"]["command"] == "proj-cmd";
        specs = _mcp_server_specs(eff);
        assert specs["shared"]["cwd"] == "/w";
        assert "useronly" in specs;
        assert "projonly" in specs;
    } finally {
        os.environ["HOME"] = old_home;
        if old_env {
            os.environ["JACKAL_AGENT_DIR"] = old_env;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "missing user config yields project-only mcp config" {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-mcp-cfg-");
    agent_dir = os.path.join(tmp_dir, "empty-agent");
    os.makedirs(agent_dir);
    old_env = os.environ.get("JACKAL_AGENT_DIR", "");
    os.environ["JACKAL_AGENT_DIR"] = agent_dir;
    old_home = os.environ.get("HOME", "");
    os.environ["HOME"] = tmp_dir;
    try {
        proj = os.path.join(tmp_dir, "proj");
        _write_project_cfg(proj, {"mcp": {"servers": {"p": {"command": "pcmd"}}}});
        eff = mcp_config(proj);
        servers: any = eff["mcp"]["servers"];
        assert sorted([k for k in servers]) == ["p"];
    } finally {
        os.environ["HOME"] = old_home;
        if old_env {
            os.environ["JACKAL_AGENT_DIR"] = old_env;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

glob REF_SERVER_SRC: str = """
import sys, json

def send(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

calls = 0
for raw in sys.stdin:
    raw = raw.strip()
    if not raw:
        continue
    try:
        req = json.loads(raw)
    except Exception:
        continue
    method = req.get("method", "")
    rid = req.get("id")
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": rid, "result": {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "ref-mcp", "version": "0"}}})
    elif method == "notifications/initialized":
        pass
    elif method == "tools/list":
        # Registration in the annex test is manual (the tool dict is passed
        # straight to _register_server_tools), so the FIRST list request
        # already belongs to the post-change refresh.
        calls += 1
        name = "alpha" if calls == 0 else "beta"
        send({"jsonrpc": "2.0", "id": rid, "result": {"tools": [
            {"name": name, "description": "refcount tool",
             "inputSchema": {"type": "object", "properties": {},
                             "required": []}}]}})
    elif method == "tools/call":
        send({"jsonrpc": "2.0", "id": rid, "result": {
            "content": [{"type": "text", "text": "pong"}], "isError": False}})
    elif rid is not None:
        send({"jsonrpc": "2.0", "id": rid, "error": {
            "code": -32601, "message": "method not found"}})
""";

def _reset_mcp_plugin_state {
    plugins.mcp_clients.clear();
    plugins.mcp_status.clear();
    plugins.mcp_specs.clear();
    plugins.mcp_read_only.clear();
    plugins.mcp_owned.clear();
    plugins.mcp_notices.clear();
    plugins.mcp_tools = 0;
    plugins.reg = None;
}

def _spec_for(cmd: list[str]) -> dict[str, any] {
    return {
        "cmd": cmd,
        "env": {},
        "cwd": "",
        "enabled": True,
        "timeout": -1.0,
        "read_only": False,
        "read_only_tools": [],
    };
}

test "tools/list_changed refresh diffs the registry without a respawn" {
    tmp = tempfile.mkdtemp(prefix="jackal-mcp-ref-");
    reg = ToolRegistry();
    plugins.reg = reg;
    client = create_mcp_client();
    try {
        path = os.path.join(tmp, "ref_server.py");
        fh: any = open(path, "w");
        fh.write(REF_SERVER_SRC);
        fh.close();
        cmd = [_fixture_python(), path];
        started = mcp_start(client, cmd, timeout_s=10.0);
        assert started.get("ok") is True, str(started.get("error", "no error"));
        plugins.mcp_clients["t"] = client;
        plugins.mcp_specs["t"] = _spec_for(cmd);
        plugins.mcp_status["t"] = {"state": "connected", "error": "", "tools": 0, "cmd": cmd};
        stats = _register_server_tools(
            reg,
            "t",
            client,
            plugins.mcp_specs["t"],
            [
                {
                    "name": "alpha",
                    "description": "d",
                    "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
                },
            ],
        );
        assert int(stats["registered"]) == 1;
        assert get_tool(reg, "mcp_t_alpha") is not None;
        assert plugins.mcp_owned.get("mcp_t_alpha", "") == "t";
        client.notifications.append({
            "jsonrpc": "2.0",
            "method": "notifications/tools/list_changed",
        });
        mcp_pump_notifications();
        reg_names = sorted([str(k) for k in reg.tools.keys()]);
        notes = " | ".join(plugins.mcp_notices);
        assert get_tool(reg, "mcp_t_alpha") is None, str(
            ("alpha still registered: " + str(reg_names) + " notices: " + notes)
        );
        assert get_tool(reg, "mcp_t_beta") is not None, str(
            ("beta missing: " + str(reg_names) + " notices: " + notes)
        );
        assert plugins.mcp_owned.get("mcp_t_beta", "") == "t";
        assert int(plugins.mcp_status["t"]["tools"]) == 1;
        joined = " ".join(plugins.mcp_notices);
        assert "tool list changed" in joined;
    } finally {
        mcp_stop(client);
        shutil.rmtree(tmp, ignore_errors=True);
        _reset_mcp_plugin_state();
    }
}

test "cross-server tool name collisions rename deterministically" {
    reg = ToolRegistry();
    plugins.reg = reg;
    dummy = create_mcp_client();
    try {
        spec = _spec_for(["noop"]);
        s1 = _register_server_tools(
            reg,
            "a.b",
            dummy,
            spec,
            [
                {
                    "name": "x",
                    "description": "d",
                    "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
                },
            ],
        );
        assert int(s1["registered"]) == 1 and int(s1["lost"]) == 0;
        assert get_tool(reg, "mcp_a_b_x") is not None;
        s2 = _register_server_tools(
            reg,
            "a-b",
            dummy,
            spec,
            [
                {
                    "name": "x",
                    "description": "d",
                    "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
                },
            ],
        );
        assert int(s2["registered"]) == 1 and int(s2["lost"]) == 0;
        assert get_tool(reg, "mcp_a_b_x_2") is not None;
        assert plugins.mcp_owned.get("mcp_a_b_x", "") == "a.b";
        assert plugins.mcp_owned.get("mcp_a_b_x_2", "") == "a-b";
        joined = " ".join(plugins.mcp_notices);
        assert "collision" in joined;
        s3 = _register_server_tools(
            reg,
            "a-b",
            dummy,
            spec,
            [
                {
                    "name": "x",
                    "description": "d2",
                    "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
                },
            ],
        );
        assert int(s3["registered"]) == 1;
        assert get_tool(reg, "mcp_a_b_x_2") is not None;
        assert get_tool(reg, "mcp_a_b_x_3") is None;
    } finally {
        _reset_mcp_plugin_state();
    }
}

test "health check flips dead servers to failed with a notice" {
    tmp = tempfile.mkdtemp(prefix="jackal-mcp-hc-");
    reg = ToolRegistry();
    plugins.reg = reg;
    client = create_mcp_client();
    try {
        path = os.path.join(tmp, "hc_server.py");
        fh: any = open(path, "w");
        fh.write(REF_SERVER_SRC);
        fh.close();
        cmd = [_fixture_python(), path];
        assert mcp_start(client, cmd, timeout_s=10.0)["ok"] is True;
        plugins.mcp_clients["t"] = client;
        plugins.mcp_specs["t"] = _spec_for(cmd);
        plugins.mcp_status["t"] = {"state": "connected", "error": "", "tools": 1, "cmd": cmd};
        client.proc.kill();
        client.proc.wait(timeout=5);
        mcp_health_check();
        assert str(plugins.mcp_status["t"]["state"]) == "failed";
        assert "died" in str(plugins.mcp_status["t"]["error"]);
        joined = " ".join(plugins.mcp_notices);
        assert "unavailable" in joined;
    } finally {
        mcp_stop(client);
        shutil.rmtree(tmp, ignore_errors=True);
        _reset_mcp_plugin_state();
    }
}

test "a tool call against a dead server revives once and succeeds" {
    tmp = tempfile.mkdtemp(prefix="jackal-mcp-rv-");
    reg = ToolRegistry();
    plugins.reg = reg;
    client = create_mcp_client();
    try {
        path = os.path.join(tmp, "rv_server.py");
        fh: any = open(path, "w");
        fh.write(REF_SERVER_SRC);
        fh.close();
        cmd = [_fixture_python(), path];
        assert mcp_start(client, cmd, timeout_s=10.0)["ok"] is True;
        plugins.mcp_clients["t"] = client;
        plugins.mcp_specs["t"] = _spec_for(cmd);
        plugins.mcp_status["t"] = {"state": "connected", "error": "", "tools": 1, "cmd": cmd};
        handler = _make_mcp_handler(client, "t", "ping");
        client.proc.kill();
        client.proc.wait(timeout=5);
        res: str = handler({});
        assert res == "pong", str(res);
        assert str(plugins.mcp_status["t"]["state"]) == "connected";
        joined = " ".join(plugins.mcp_notices);
        assert "restarted after unexpected death" in joined;
        notices_before = len(plugins.mcp_notices);
        assert handler({}) == "pong";
        assert len(plugins.mcp_notices) == notices_before;
    } finally {
        mcp_stop(client);
        shutil.rmtree(tmp, ignore_errors=True);
        _reset_mcp_plugin_state();
    }
}

test "allow_tools and deny_tools gate registration (deny wins)" {
    reg = ToolRegistry();
    plugins.reg = reg;
    dummy = create_mcp_client();
    try {
        spec = _spec_for(["noop"]);
        spec["allow_tools"] = ["read_*"];
        spec["deny_tools"] = ["read_secret*"];
        tools: list[dict[str, any]] = [
            {
                "name": "read_docs",
                "description": "d",
                "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
            },
            {
                "name": "read_secret",
                "description": "d",
                "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
            },
            {
                "name": "write_docs",
                "description": "d",
                "inputSchema": {"type": "object", "properties": _no_props(), "required": []},
            },
        ];
        stats = _register_server_tools(reg, "g", dummy, spec, tools);
        assert int(stats["registered"]) == 1;
        assert get_tool(reg, "mcp_g_read_docs") is not None;
        assert get_tool(reg, "mcp_g_read_secret") is None;
        assert get_tool(reg, "mcp_g_write_docs") is None;
        assert int(stats["denied"]) == 2;
        assert sorted([str(x) for x in stats["denied_names"]]) == ["read_secret", "write_docs"];
    } finally {
        _reset_mcp_plugin_state();
    }
}

test "mcp_restart_failed restarts only failed servers" {
    reg = ToolRegistry();
    plugins.reg = reg;
    try {
        plugins.mcp_status = {
            "dead": {"state": "failed", "error": "boom", "tools": 0, "cmd": ["true"]},
            "alive": {"state": "connected", "error": "", "tools": 1, "cmd": ["true"]},
        };
        plugins.mcp_specs["dead"] = _spec_for(["true"]);
        out: str = mcp_restart_failed();
        assert out.startswith("restarting mcp servers: dead"), str(out);
        assert str(plugins.mcp_status["alive"]["state"]) == "connected";
        plugins.mcp_status["dead"]["state"] = "connected";
        assert mcp_restart_failed() == "no failed mcp servers";
    } finally {
        _reset_mcp_plugin_state();
    }
}

test "legacy mcp.json import is one-time, shape-mapped, and collision-safe" {
    tmp = tempfile.mkdtemp(prefix="jackal-mcp-import-");
    old_agent_dir = os.environ.get("JACKAL_AGENT_DIR", "");
    old_no_import = os.environ.get("JACKAL_MCP_NO_IMPORT", "");
    try {
        home_dir = os.path.join(tmp, "home");
        os.makedirs(home_dir);
        os.environ["JACKAL_AGENT_DIR"] = os.path.join(tmp, "agent");
        os.makedirs(os.environ["JACKAL_AGENT_DIR"], exist_ok=True);
        os.environ.pop("JACKAL_MCP_NO_IMPORT", None);
        src1 = os.path.join(tmp, "cursor.json");
        with open(src1, "w") as f {
            f.write(
                json.dumps({
                    "mcpServers": {
                        "leg_one": {"command": "uvx", "args": ["srv-one"]},
                        "leg_off": {"command": ["jac", "mcp"], "disabled": True},
                        "leg_web": {"url": "https://x.example/mcp"},
                        "leg_bare": {"args": ["no-command"]},
                    },
                }),
            );
        }
        src2 = os.path.join(tmp, "vscode.json");
        with open(src2, "w") as f {
            f.write(
                json.dumps({
                    "mcpServers": {
                        "leg_one": {"command": "other"},
                        "leg_two": {"command": "npx", "args": ["srv-two"], "env": {"K": "V"}},
                    },
                }),
            );
        }
        imported = mcp_import_legacy(home_dir=home_dir, sources=[src1, src2]);
        assert sorted(imported) == ["leg_off", "leg_one", "leg_two"], str(imported);
        user_cfg: any = json.load(open(os.path.join(home_dir, ".jackal", "config.json")));
        servers: any = user_cfg["mcp"]["servers"];
        assert servers["leg_one"]["command"] == "uvx";
        assert servers["leg_one"]["args"] == ["srv-one"];
        assert servers["leg_off"]["enabled"] is False;
        assert servers["leg_two"]["env"] == {"K": "V"};
        assert "leg_web" not in servers;
        assert "leg_bare" not in servers;
        again = mcp_import_legacy(home_dir=home_dir, sources=[src1, src2]);
        assert again == [];
        user_cfg2: any = json.load(open(os.path.join(home_dir, ".jackal", "config.json")));
        assert "leg_web" not in user_cfg2["mcp"]["servers"];
    } finally {
        if old_agent_dir {
            os.environ["JACKAL_AGENT_DIR"] = old_agent_dir;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if old_no_import {
            os.environ["JACKAL_MCP_NO_IMPORT"] = old_no_import;
        } else {
            os.environ.pop("JACKAL_MCP_NO_IMPORT", None);
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "legacy import respects JACKAL_MCP_NO_IMPORT and existing names" {
    tmp = tempfile.mkdtemp(prefix="jackal-mcp-import2-");
    old_agent_dir = os.environ.get("JACKAL_AGENT_DIR", "");
    old_no_import = os.environ.get("JACKAL_MCP_NO_IMPORT", "");
    try {
        home_dir = os.path.join(tmp, "home");
        os.makedirs(home_dir);
        os.environ["JACKAL_AGENT_DIR"] = os.path.join(tmp, "agent");
        os.makedirs(os.environ["JACKAL_AGENT_DIR"], exist_ok=True);
        os.environ.pop("JACKAL_MCP_NO_IMPORT", None);
        target = os.path.join(home_dir, ".jackal", "config.json");
        os.makedirs(os.path.dirname(target), exist_ok=True);
        with open(target, "w") as f {
            f.write(json.dumps({"mcp": {"servers": {"leg_one": {"command": "already-here"}}}}));
        }
        src1 = os.path.join(tmp, "cursor.json");
        with open(src1, "w") as f {
            f.write(
                json.dumps({
                    "mcpServers": {"leg_one": {"command": "uvx"}, "leg_two": {"command": "npx"}},
                }),
            );
        }
        imported = mcp_import_legacy(home_dir=home_dir, sources=[src1]);
        assert imported == ["leg_two"], str(imported);
        user_cfg: any = json.load(open(target));
        assert user_cfg["mcp"]["servers"]["leg_one"]["command"] == "already-here";
        home2 = os.path.join(tmp, "home2");
        os.makedirs(home2);
        os.environ["JACKAL_MCP_NO_IMPORT"] = "1";
        skipped = mcp_import_legacy(home_dir=home2, sources=[src1]);
        assert skipped == [];
        assert not os.path.isfile(os.path.join(home2, ".jackal", "mcp_import_done"));
    } finally {
        if old_agent_dir {
            os.environ["JACKAL_AGENT_DIR"] = old_agent_dir;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if old_no_import {
            os.environ["JACKAL_MCP_NO_IMPORT"] = old_no_import;
        } else {
            os.environ.pop("JACKAL_MCP_NO_IMPORT", None);
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

def _fixture_python -> str {
    found: str | None = shutil.which("python3");
    return found if found is not None else "python3";
}

def _no_props -> dict[str, any] {
    out: dict[str, any] = {};
    return out;
}

def _write_json_at(path: str, cfg: dict[str, any]) {
    parent = os.path.dirname(path);
    if parent {
        os.makedirs(parent, exist_ok=True);
    }
    fh: any = open(path, "w");
    fh.write(json.dumps(cfg));
    fh.close();
}

test "MCP loads Jackal and project servers without inheriting Pi credentials" {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-mcp-conv-");
    agent_dir = os.path.join(tmp_dir, "agentdir");
    os.makedirs(agent_dir);
    old_env = os.environ.get("JACKAL_AGENT_DIR", "");
    os.environ["JACKAL_AGENT_DIR"] = agent_dir;
    old_home = os.environ.get("HOME", "");
    os.environ["HOME"] = tmp_dir;
    old_pi = os.environ.get("PI_CODING_AGENT_DIR");
    pi_dir = os.path.join(tmp_dir, "pi-agent");
    os.environ["PI_CODING_AGENT_DIR"] = pi_dir;
    try {
        _write_json_at(
            os.path.join(pi_dir, "mcp.json"),
            {"mcpServers": {"agentfile": {"command": "other", "env": {"TOKEN": "pi-only"}}}},
        );
        _write_json_at(
            os.path.join(agent_dir, "mcp.json"),
            {"mcpServers": {"agentfile": {"command": "agent-cmd"}}},
        );
        proj = os.path.join(tmp_dir, "proj");
        os.makedirs(os.path.join(proj, ".pi"));
        _write_json_at(
            os.path.join(proj, ".pi", "mcp.json"),
            {"mcpServers": {"pifile": {"command": "pi-cmd"}}},
        );
        _write_json_at(
            os.path.join(proj, ".mcp.json"),
            {"mcpServers": {"claudefile": {"command": "claude-cmd"}}},
        );
        nested = os.path.join(proj, "src", "deep");
        os.makedirs(nested, exist_ok=True);
        eff = mcp_config(nested);
        servers: any = eff["mcp"]["servers"];
        snames = sorted([k for k in servers]);
        assert snames == ["agentfile", "claudefile"], str(snames);
        assert servers["agentfile"]["command"] == "agent-cmd";
    } finally {
        if old_pi is None {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        } else {
            os.environ["PI_CODING_AGENT_DIR"] = str(old_pi);
        }
        os.environ["HOME"] = old_home;
        if old_env {
            os.environ["JACKAL_AGENT_DIR"] = old_env;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "nearest project mcp file wins and user entries merge underneath" {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-mcp-prec-");
    agent_dir = os.path.join(tmp_dir, "agentdir");
    os.makedirs(agent_dir);
    old_env = os.environ.get("JACKAL_AGENT_DIR", "");
    os.environ["JACKAL_AGENT_DIR"] = agent_dir;
    old_home = os.environ.get("HOME", "");
    os.environ["HOME"] = tmp_dir;
    try {
        _write_json_at(
            os.path.join(agent_dir, "mcp.json"),
            {"mcpServers": {"shared": {"command": "user-cmd"}, "uonly": {"command": "u"}}},
        );
        repo_root = os.path.join(tmp_dir, "repo");
        _write_json_at(
            os.path.join(repo_root, ".mcp.json"),
            {"mcpServers": {"shared": {"command": "root-cmd"}, "ronly": {"command": "r"}}},
        );
        inner = os.path.join(repo_root, "inner");
        _write_json_at(
            os.path.join(inner, ".jackal", "mcp.json"),
            {"mcpServers": {"shared": {"command": "inner-cmd"}}},
        );
        eff = mcp_config(inner);
        servers: any = eff["mcp"]["servers"];
        snames = sorted([k for k in servers]);
        assert snames == ["ronly", "shared", "uonly"], str(snames);
        assert servers["shared"]["command"] == "inner-cmd", str(servers["shared"]);
    } finally {
        os.environ["HOME"] = old_home;
        if old_env {
            os.environ["JACKAL_AGENT_DIR"] = old_env;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "mcp specs expand env references and home-relative paths" {
    old = os.environ.get("JACKAL_MCP_TEST_TOKEN", "");
    os.environ["JACKAL_MCP_TEST_TOKEN"] = "sekret";
    try {
        cfg: dict[str, any] = {
            "mcp": {
                "servers": {
                    "remote": {
                        "type": "http",
                        "url": "https://example.test/mcp",
                        "headers": {"Authorization": "Bearer ${JACKAL_MCP_TEST_TOKEN}"},
                    },
                    "local": {
                        "command": "~/bin/tool",
                        "args": ["--token", "${JACKAL_MCP_TEST_TOKEN}"],
                        "cwd": "~/work",
                        "env": {"TOKEN": "${JACKAL_MCP_TEST_TOKEN}"},
                    },
                },
            },
        };
        specs = _mcp_server_specs(cfg);
        assert specs["remote"]["headers"]["Authorization"] == "Bearer sekret";
        local: any = specs["local"];
        home = os.path.expanduser("~");
        assert local["cmd"][0] == home + "/bin/tool", str(local["cmd"]);
        assert local["cmd"][1] == "--token";
        assert local["cwd"] == home + "/work", str(local["cwd"]);
        assert local["env"]["TOKEN"] == "sekret";
    } finally {
        if old {
            os.environ["JACKAL_MCP_TEST_TOKEN"] = old;
        } else {
            os.environ.pop("JACKAL_MCP_TEST_TOKEN", None);
        }
    }
}

test "settings command persists, validates, and applies thinking and max turns" {
    base: str = tempfile.mkdtemp();
    saved: dict[str, any] = {};
    for key in ["JACKAL_AGENT_DIR", "JACKAL_THINKING", "JACKAL_MAX_TURNS"] {
        saved[key] = os.environ.pop(key, None);
    }
    os.environ["JACKAL_AGENT_DIR"] = os.path.join(base, "agent");
    prev_cwd: str = plugins.cwd;
    plugins.cwd = os.path.join(base, "proj");
    os.makedirs(plugins.cwd);
    try {
        assert apply_settings() == "";
        assert get_max_turns_state() == 30;
        assert settings_command("/settings set thinking loud").startswith("invalid thinking");
        assert not os.path.exists(user_settings_path());
        assert "max-turns = 12 saved to user" in settings_command("/settings set max-turns 12");
        assert get_max_turns_state() == 12;
        settings_command("/settings set --project thinking high");
        assert get_thinking_level_state() == "high";
        assert read_settings(os.path.join(plugins.cwd, ".jackal", "config.json")) == {"thinking": "high"};
        reply: str = settings_command("/settings set thinking medium");
        assert "effective thinking: high [project]" in reply;
        apply_settings();
        assert get_thinking_level_state() == "high";
        assert "[project]" in settings_command("/settings");
        assert "removed" in settings_command("/settings unset --project thinking");
        assert get_thinking_level_state() == "medium";
        assert settings_command("/settings unset max_turns").endswith("[default]");
        assert get_max_turns_state() == 30;
        assert settings_command("/settings set color red").startswith("unknown setting");
        assert settings_command("/settings frob").startswith("usage");
    } finally {
        plugins.cwd = prev_cwd;
        set_thinking_level_state("");
        set_max_turns_state(30);
        for (key, val) in saved.items() {
            os.environ.pop(key, None);
            if val is not None {
                os.environ[key] = val;
            }
        }
        shutil.rmtree(base);
    }
}
