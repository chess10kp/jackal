import json;
import os;
import shutil;
import tempfile;

import from .project_trust {
    canonical_path,
    default_project_trust,
    has_project_resources,
    nearest_trust_entry,
    read_trust_store,
    remember_trust,
    stored_trust_decision,
    trust_env_override,
    trust_file_paths,
    trust_note,
}

obj _TrustEnv {
    has base: str = "",
        jackal_dir: str = "",
        pi_dir: str = "",
        project: str = "",
        old_pi: any = None,
        old_agent: any = None,
        old_flag: any = None;
}

def _enter_env -> _TrustEnv {
    base: str = tempfile.mkdtemp(prefix="jackal-trust-");
    env = _TrustEnv(
        base=base,
        jackal_dir=os.path.join(base, "jackal-agent"),
        pi_dir=os.path.join(base, "pi-agent"),
        project=os.path.join(base, "project"),
    );
    os.makedirs(env.jackal_dir, exist_ok=True);
    os.makedirs(env.pi_dir, exist_ok=True);
    os.makedirs(os.path.join(env.project, ".pi", "extensions"), exist_ok=True);
    env.old_pi = os.environ.get("PI_CODING_AGENT_DIR");
    env.old_agent = os.environ.get("JACKAL_AGENT_DIR");
    env.old_flag = os.environ.get("JACKAL_TRUST_PROJECT");
    os.environ["PI_CODING_AGENT_DIR"] = env.pi_dir;
    os.environ["JACKAL_AGENT_DIR"] = env.jackal_dir;
    os.environ.pop("JACKAL_TRUST_PROJECT", None);
    return env;
}

def _leave_env(env: _TrustEnv) {
    for name in ["PI_CODING_AGENT_DIR", "JACKAL_AGENT_DIR", "JACKAL_TRUST_PROJECT"] {
        os.environ.pop(str(name), None);
    }
    if env.old_pi is not None {
        os.environ["PI_CODING_AGENT_DIR"] = str(env.old_pi);
    }
    if env.old_agent is not None {
        os.environ["JACKAL_AGENT_DIR"] = str(env.old_agent);
    }
    if env.old_flag is not None {
        os.environ["JACKAL_TRUST_PROJECT"] = str(env.old_flag);
    }
    shutil.rmtree(env.base, ignore_errors=True);
}

def _write_json(path: str, data: any) {
    parent: str = os.path.dirname(path);
    if parent and not os.path.isdir(parent) {
        os.makedirs(parent, exist_ok=True);
    }
    with open(path, "w", encoding="utf-8") as fh {
        fh.write(json.dumps(data));
    }
}

test "trust files are read from the jackal agent dir before pi's" {
    env = _enter_env();
    try {
        paths: list[str] = trust_file_paths();
        assert len(paths) == 2, str(paths);
        assert paths[0] == os.path.join(env.jackal_dir, "trust.json"), str(paths[0]);
        assert paths[1] == os.path.join(env.pi_dir, "trust.json"), str(paths[1]);
    } finally {
        _leave_env(env);
    }
}

test "stored decisions apply to the closest ancestor" {
    env = _enter_env();
    try {
        child: str = os.path.join(env.project, "nested", "deep");
        os.makedirs(child, exist_ok=True);
        store_path: str = os.path.join(env.jackal_dir, "trust.json");
        _write_json(store_path, {canonical_path(env.project): True});
        assert stored_trust_decision(child) is True;
        _write_json(store_path, {canonical_path(child): False});
        assert stored_trust_decision(child) is False;
        _write_json(store_path, {"/nonexistent-elsewhere": True});
        assert stored_trust_decision(child) is None;
    } finally {
        _leave_env(env);
    }
}

test "pi's trust file is honoured when jackal has no decision" {
    env = _enter_env();
    try {
        _write_json(os.path.join(env.pi_dir, "trust.json"), {canonical_path(env.project): True});
        assert stored_trust_decision(env.project) is True;
    } finally {
        _leave_env(env);
    }
}

test "remember_trust writes a sorted store and is honoured next time" {
    env = _enter_env();
    try {
        second: str = os.path.join(env.base, "another");
        os.makedirs(second, exist_ok=True);
        assert remember_trust(env.project, True) is True;
        assert remember_trust(second, False) is True;
        assert stored_trust_decision(env.project) is True;
        assert stored_trust_decision(second) is False;
        store_path: str = os.path.join(env.jackal_dir, "trust.json");
        store: dict[str, any] = read_trust_store(store_path);
        assert len(store) == 2, str(store);
        with open(store_path, "r", encoding="utf-8") as fh {
            raw: str = fh.read();
        }
        assert raw.index(canonical_path(second)) < raw.index(canonical_path(env.project)), raw;
        assert raw.endswith("\n"), raw;
    } finally {
        _leave_env(env);
    }
}

test "read_trust_store ignores non-boolean values and bad json" {
    env = _enter_env();
    try {
        path: str = os.path.join(env.jackal_dir, "trust.json");
        _write_json(path, {"/a": True, "/b": "yes", "/c": None, "/d": False});
        store: dict[str, any] = read_trust_store(path);
        assert store == {"/a": True, "/d": False}, str(store);
        with open(path, "w", encoding="utf-8") as fh {
            fh.write("{not json");
        }
        assert read_trust_store(path) == {};
    } finally {
        _leave_env(env);
    }
}

test "env override wins and parses common spellings" {
    env = _enter_env();
    try {
        assert trust_env_override() is None;
        for raw in ["1", "true", "YES", "on", "approve"] {
            os.environ["JACKAL_TRUST_PROJECT"] = raw;
            assert trust_env_override() is True, raw;
        }
        for raw in ["0", "false", "No", "off", "deny"] {
            os.environ["JACKAL_TRUST_PROJECT"] = raw;
            assert trust_env_override() is False, raw;
        }
        os.environ["JACKAL_TRUST_PROJECT"] = "maybe";
        assert trust_env_override() is None;
    } finally {
        _leave_env(env);
    }
}

test "default_project_trust reads jackal config then pi settings" {
    env = _enter_env();
    try {
        assert default_project_trust() == "ask";
        _write_json(os.path.join(env.pi_dir, "settings.json"), {"defaultProjectTrust": "always"});
        assert default_project_trust() == "always";
        _write_json(os.path.join(env.jackal_dir, "config.json"), {"defaultProjectTrust": "never"});
        assert default_project_trust() == "never";
        _write_json(os.path.join(env.jackal_dir, "config.json"), {"defaultProjectTrust": "bogus"});
        assert default_project_trust() == "always";
    } finally {
        _leave_env(env);
    }
}

test "has_project_resources sees .pi extensions and trust_note names the store" {
    env = _enter_env();
    try {
        assert has_project_resources(env.project) is True;
        empty: str = os.path.join(env.base, "empty");
        os.makedirs(empty, exist_ok=True);
        assert has_project_resources(empty) is False, empty;
        note: str = trust_note(env.project);
        assert "not trusted" in note, note;
        assert "JACKAL_TRUST_PROJECT" in note, note;
        assert os.path.join(env.jackal_dir, "trust.json") in note, note;
    } finally {
        _leave_env(env);
    }
}

test "nearest_trust_entry matches canonical paths" {
    env = _enter_env();
    try {
        store: dict[str, any] = {canonical_path(env.project) + "/": True};
        found: any = nearest_trust_entry(store, os.path.join(env.project, "x"));
        assert found is True, str(found);
    } finally {
        _leave_env(env);
    }
}
