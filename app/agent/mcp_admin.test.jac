import json;
import os;
import shutil;
import socket;
import tempfile;
import time;
import urllib.parse;
import urllib.request;

import from .mcp_admin {
    MCP_SCOPE_GLOBAL,
    MCP_SCOPE_PROJECT,
    mcp_add,
    mcp_add_usage,
    mcp_config_servers,
    mcp_drop_server,
    mcp_list_text,
    mcp_name_valid,
    mcp_parse_add,
    mcp_put_server,
    mcp_read_config,
    mcp_remove,
    mcp_scope_path,
    mcp_server_origin,
    mcp_show
}

obj _Env {
    has agent_dir: str = "",
        cwd: str = "",
        old_agent: any = None,
        old_home: str = "",
        old_cwd: str = "";
}

def _enter_env -> _Env {
    base: str = tempfile.mkdtemp(prefix="jackal-mcp-admin-");
    env = _Env(agent_dir=os.path.join(base, "agent"), cwd=os.path.join(base, "proj"));
    os.makedirs(env.agent_dir, exist_ok=True);
    os.makedirs(env.cwd, exist_ok=True);
    env.old_agent = os.environ.get("JACKAL_AGENT_DIR");
    env.old_cwd = os.getcwd();
    env.old_home = os.environ.get("HOME", "");
    os.environ["HOME"] = base;
    os.environ["JACKAL_AGENT_DIR"] = env.agent_dir;
    os.chdir(env.cwd);
    return env;
}

def _leave_env(env: _Env) {
    if env.old_agent is None {
        os.environ.pop("JACKAL_AGENT_DIR", None);
    } else {
        os.environ["JACKAL_AGENT_DIR"] = str(env.old_agent);
    }
    os.environ["HOME"] = str(env.old_home);
    os.chdir(env.old_cwd);
    shutil.rmtree(os.path.dirname(env.agent_dir), ignore_errors=True);
}

test "mcp add parses stdio and http shapes" {
    parsed: dict[str, any] = mcp_parse_add("files -- npx -y server-fs .");
    assert bool(parsed.get("ok", False)), str(parsed);
    assert str(parsed.get("kind", "")) == "stdio", str(parsed);
    assert str(parsed.get("name", "")) == "files", str(parsed);
    assert len(parsed.get("cmd", [])) == 4, str(parsed);

    web: dict[str, any] = mcp_parse_add("--project --header X-A=1 docs https://example.com/mcp");
    assert bool(web.get("ok", False)), str(web);
    assert str(web.get("kind", "")) == "http", str(web);
    assert str(web.get("scope", "")) == MCP_SCOPE_PROJECT, str(web);
    assert str(web.get("url", "")) == "https://example.com/mcp", str(web);
    headers: any = web.get("headers", {});
    assert isinstance(headers, dict), str(headers);
    assert str(headers.get("X-A", "")) == "1", str(headers);

    envv: dict[str, any] = mcp_parse_add("--global --env TOKEN=${T} tool -- run --flag");
    assert str(envv.get("scope", "")) == MCP_SCOPE_GLOBAL, str(envv);
    env_map: any = envv.get("env", {});
    assert isinstance(env_map, dict), str(env_map);
    assert str(env_map.get("TOKEN", "")) == "${T}", str(env_map);
}

test "mcp add rejects bad names and missing targets" {
    bad: dict[str, any] = mcp_parse_add("bad name https://x.dev/mcp");
    assert not bool(bad.get("ok", False)), str(bad);
    assert not mcp_name_valid("bad name");
    assert mcp_name_valid("ok_name-1");

    missing: dict[str, any] = mcp_parse_add("solo");
    assert not bool(missing.get("ok", False)), str(missing);
    assert "usage" in mcp_add_usage();
}

test "mcp add writes the agent-dir file and keeps other keys" {
    env = _enter_env();
    try {
        global_path: str = mcp_scope_path(MCP_SCOPE_GLOBAL);
        assert global_path == os.path.join(env.agent_dir, "mcp.json"), global_path;
        seed: dict[str, any] = {"theme": "dark", "mcpServers": {"keep": {"url": "https://keep.dev/mcp"}}};
        fh: any = open(global_path, "w", encoding="utf-8");
        fh.write(json.dumps(seed));
        fh.close();

        out: str = mcp_add("docs https://docs.dev/mcp", env.cwd);
        assert "added docs" in out, out;
        cfg: dict[str, any] = mcp_read_config(global_path);
        assert str(cfg.get("theme", "")) == "dark", str(cfg);
        servers: dict[str, any] = mcp_config_servers(global_path);
        assert "keep" in servers, str(servers);
        assert "docs" in servers, str(servers);
        docs: any = servers.get("docs", {});
        assert isinstance(docs, dict), str(docs);
        assert str(docs.get("url", "")) == "https://docs.dev/mcp", str(docs);
        assert str(docs.get("type", "")) == "http", str(docs);

        stdio_out: str = mcp_add("files -- npx -y fs .", env.cwd);
        assert "added files" in stdio_out, stdio_out;
        files: any = mcp_config_servers(global_path).get("files", {});
        assert isinstance(files, dict), str(files);
        assert str(files.get("command", "")) == "npx", str(files);
        assert str(files.get("type", "")) == "stdio", str(files);
        args: any = files.get("args", []);
        assert isinstance(args, list) and len(args) == 3, str(args);
    } finally {
        _leave_env(env);
    }
}

test "mcp add --project writes ./.mcp.json and origin resolves" {
    env = _enter_env();
    try {
        out: str = mcp_add("--project local -- ./run-server", env.cwd);
        assert "added local" in out, out;
        path: str = os.path.join(env.cwd, ".mcp.json");
        assert os.path.isfile(path), path;
        assert mcp_server_origin("local", env.cwd) == path, mcp_server_origin("local", env.cwd);
        servers: dict[str, any] = mcp_config_servers(path);
        assert "local" in servers, str(servers);
    } finally {
        _leave_env(env);
    }
}

test "mcp show describes a configured server" {
    env = _enter_env();
    try {
        mcp_add("--header \"Authorization=Bearer x\" docs https://docs.dev/mcp", env.cwd);
        text: str = mcp_show("docs", env.cwd);
        assert "mcp: docs" in text, text;
        assert "type http" in text, text;
        assert "https://docs.dev/mcp" in text, text;
        assert "headers Authorization" in text, text;
        assert "configured in" in text, text;

        missing: str = mcp_show("nope", env.cwd);
        assert missing.startswith("! mcp:"), missing;
    } finally {
        _leave_env(env);
    }
}

test "mcp remove drops the entry from every file" {
    env = _enter_env();
    try {
        mcp_add("docs https://docs.dev/mcp", env.cwd);
        mcp_add("--project docs https://docs.dev/mcp", env.cwd);
        global_path: str = mcp_scope_path(MCP_SCOPE_GLOBAL);
        project_path: str = os.path.join(env.cwd, ".mcp.json");
        assert "docs" in mcp_config_servers(global_path), "global seed";
        assert "docs" in mcp_config_servers(project_path), "project seed";

        out: str = mcp_remove("docs", env.cwd);
        assert "removed docs" in out, out;
        assert "docs" not in mcp_config_servers(global_path), "global leftover";
        assert "docs" not in mcp_config_servers(project_path), "project leftover";

        again: str = mcp_remove("docs", env.cwd);
        assert again.startswith("! mcp:"), again;
    } finally {
        _leave_env(env);
    }
}

test "mcp list text reports names with their source file" {
    env = _enter_env();
    try {
        empty: str = mcp_list_text(env.cwd);
        assert "no servers configured" in empty, empty;
        mcp_add("docs https://docs.dev/mcp", env.cwd);
        listed: str = mcp_list_text(env.cwd);
        assert "docs" in listed, listed;
        assert "https://docs.dev/mcp" in listed, listed;
        assert "mcp.json" in listed, listed;
    } finally {
        _leave_env(env);
    }
}

test "mcp put and drop ignore unrelated keys in the file" {
    env = _enter_env();
    try {
        path: str = mcp_scope_path(MCP_SCOPE_GLOBAL);
        fh: any = open(path, "w", encoding="utf-8");
        fh.write(json.dumps({"other": [1, 2], "mcpServers": {"a": {"url": "https://a.dev/mcp"}}}));
        fh.close();
        written: str = mcp_put_server(MCP_SCOPE_GLOBAL, "b", {"url": "https://b.dev/mcp"}, env.cwd);
        assert written == path, written;
        cfg: dict[str, any] = mcp_read_config(path);
        other: any = cfg.get("other", []);
        assert isinstance(other, list) and len(other) == 2, str(other);
        servers: dict[str, any] = mcp_config_servers(path);
        assert "a" in servers and "b" in servers, str(servers);
        dropped: list[str] = mcp_drop_server("b", env.cwd);
        assert dropped == [path], str(dropped);
        assert "b" not in mcp_config_servers(path), "b leftover";
    } finally {
        _leave_env(env);
    }
}
