import os;
import json;
import tempfile;
import shutil;

def _with_env(agent_dir: str) -> dict[str, any] {
    saved: dict[str, any] = {};
    for key in ["JACKAL_AGENT_DIR", "JACKAL_MODEL", "JACKAL_THINKING", "JACKAL_MAX_TURNS"] {
        saved[key] = os.environ.pop(key, None);
    }
    os.environ["JACKAL_AGENT_DIR"] = agent_dir;
    return saved;
}

def _restore_env(saved: dict[str, any]) {
    for (key, val) in saved.items() {
        os.environ.pop(key, None);
        if val is not None {
            os.environ[key] = val;
        }
    }
}

test "parse setting normalizes and rejects bad values" {
    assert parse_setting("thinking", " HIGH ") == {"value": "high"};
    assert "error" in parse_setting("thinking", "extreme");
    assert parse_setting("max-turns", "12") == {"value": 12};
    assert parse_setting("max-turns", 7) == {"value": 7};
    assert "error" in parse_setting("max-turns", "0");
    assert "error" in parse_setting("max-turns", "1001");
    assert "error" in parse_setting("max-turns", True);
    assert "error" in parse_setting("model", "a b");
    assert "error" in parse_setting("model", 5);
    assert setting_name("max_turns") == "max-turns";
    assert setting_name("maxTurns") == "max-turns";
    assert setting_name("color") == "";
}

test "write setting preserves other keys and drops empty section" {
    base: str = tempfile.mkdtemp();
    path: str = os.path.join(base, "nested", "config.json");
    os.makedirs(os.path.dirname(path));
    with open(path, "w") as fh {
        fh.write(json.dumps({"mcp": {"servers": {}}, "settings": {"other": 1}}));
    }
    assert write_setting(path, "max-turns", 9) == "";
    assert json.load(open(path)) == {"mcp": {"servers": {}}, "settings": {"other": 1, "maxTurns": 9}};
    assert write_setting(path, "max-turns", None) == "";
    assert write_setting(path, "model", None) == "";
    assert json.load(open(path)) == {"mcp": {"servers": {}}, "settings": {"other": 1}};
    with open(path, "w") as fh {
        fh.write("{broken");
    }
    assert write_setting(path, "model", "x/y").startswith("cannot update");
    assert open(path).read() == "{broken";
    fresh: str = os.path.join(base, "new", "config.json");
    assert write_setting(fresh, "thinking", "low") == "";
    assert read_settings(fresh) == {"thinking": "low"};
    shutil.rmtree(base);
}

test "resolve settings applies cli env project user precedence" {
    base: str = tempfile.mkdtemp();
    saved = _with_env(os.path.join(base, "agent"));
    try {
        proj: str = os.path.join(base, "proj");
        sub: str = os.path.join(proj, "src");
        os.makedirs(sub);
        write_setting(user_settings_path(), "model", "user/m");
        write_setting(user_settings_path(), "thinking", "low");
        write_setting(user_settings_path(), "max-turns", 40);
        assert project_settings_path(sub) == os.path.join(sub, ".jackal", "config.json");
        write_setting(os.path.join(proj, ".jackal", "config.json"), "thinking", "medium");
        write_setting(os.path.join(proj, ".jackal", "config.json"), "max-turns", "bad");
        assert project_settings_path(sub) == os.path.join(proj, ".jackal", "config.json");
        got = resolve_settings(sub, {});
        assert got["model"]["value"] == "user/m" and got["model"]["source"] == "user";
        assert got["thinking"]["value"] == "medium" and got["thinking"]["source"] == "project";
        assert got["max-turns"]["value"] == 40 and got["max-turns"]["source"] == "user";
        assert len(got["max-turns"]["warnings"]) == 1;
        os.environ["JACKAL_THINKING"] = "high";
        os.environ["JACKAL_MAX_TURNS"] = "nope";
        got = resolve_settings(sub, {"model": "cli/m", "max-turns": 0});
        assert got["model"]["source"] == "cli";
        assert got["thinking"]["value"] == "high" and got["thinking"]["source"] == "env";
        assert got["max-turns"]["value"] == 40 and len(got["max-turns"]["warnings"]) == 2;
        empty = resolve_settings(os.path.join(base, "elsewhere"), {});
        os.remove(user_settings_path());
        bare = resolve_settings(os.path.join(base, "elsewhere"), {});
        assert bare["model"] == {"value": "", "source": "default", "warnings": []};
        assert bare["max-turns"]["value"] == DEFAULT_MAX_TURNS;
        assert "[env]" in format_settings(empty, "u", "p");
    } finally {
        _restore_env(saved);
        shutil.rmtree(base);
    }
}

test "project lookup never treats the user config as a project file" {
    base: str = tempfile.mkdtemp();
    saved = _with_env(os.path.join(base, ".jackal"));
    try {
        write_setting(user_settings_path(), "thinking", "low");
        work: str = os.path.join(base, "work");
        os.makedirs(work);
        assert project_settings_path(work) == os.path.join(work, ".jackal", "config.json");
        assert resolve_settings(work, {})["thinking"]["source"] == "user";
    } finally {
        _restore_env(saved);
        shutil.rmtree(base);
    }
}
