import os;
import json;
import tempfile;
import shutil;

def _with_agent_dir(creds: dict[str, any]) -> str {
    tmp_dir = tempfile.mkdtemp(prefix="jackal-auth-env-");
    fh = open(os.path.join(tmp_dir, "auth.json"), "w");
    fh.write(json.dumps(creds));
    fh.close();
    return tmp_dir;
}

test "hydrate exports stored keys and logout clears only those" {
    key_env = _key_env("openrouter");
    assert key_env;
    saved_dir = os.environ.get("JACKAL_AGENT_DIR");
    saved_key = os.environ.pop(key_env, None);
    tmp_dir = _with_agent_dir({"openrouter": {"type": "api_key", "key": "sk-test"}});
    os.environ["JACKAL_AGENT_DIR"] = tmp_dir;
    try {
        assert "openrouter" in hydrate_auth_environment();
        assert os.environ.get(key_env) == "sk-test";
        assert stored_providers() == ["openrouter"];
        assert logout_provider("openrouter") == "logged out of openrouter";
        assert key_env not in os.environ;
        assert stored_providers() == [];
        assert logout_provider("openrouter").startswith("no stored credential");
        assert logout_provider("not-a-provider").startswith("unknown provider");
        os.environ[key_env] = "from-shell";
        assert "still set" in logout_provider("openrouter");
        assert os.environ.get(key_env) == "from-shell";
    } finally {
        os.environ.pop(key_env, None);
        if saved_key is not None {
            os.environ[key_env] = saved_key;
        }
        if saved_dir is None {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        } else {
            os.environ["JACKAL_AGENT_DIR"] = saved_dir;
        }
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "hydrate maps a stored openai key to OPENAI_API_KEY" {
    key_env = "OPENAI_API_KEY";
    saved_dir = os.environ.get("JACKAL_AGENT_DIR");
    saved_key = os.environ.pop(key_env, None);
    tmp_dir = _with_agent_dir({"openai": {"type": "api_key", "key": "sk-openai-stored"}});
    os.environ["JACKAL_AGENT_DIR"] = tmp_dir;
    try {
        assert "openai_compat" in hydrate_auth_environment();
        assert os.environ.get(key_env) == "sk-openai-stored";
    } finally {
        os.environ.pop(key_env, None);
        if saved_key is not None {
            os.environ[key_env] = saved_key;
        }
        if saved_dir is None {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        } else {
            os.environ["JACKAL_AGENT_DIR"] = saved_dir;
        }
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "credentials and endpoints in pi's agent directory are ignored" {
    names = ["JACKAL_AGENT_DIR", "PI_CODING_AGENT_DIR", "DEEPSEEK_API_KEY", "OPENAI_COMPAT_BASE"];
    saved: dict[str, str] = {};
    for name in names {
        if name in os.environ {
            saved[name] = os.environ[name];
            os.environ.pop(name, None);
        }
    }
    own_dir = _with_agent_dir({});
    pi_dir = _with_agent_dir({"deepseek": {"type": "api_key", "key": "sk-pi"}});
    models: dict[str, any] = {"providers": {"openai": {"baseUrl": "http://127.0.0.1:9/v1/"}}};
    fh = open(os.path.join(pi_dir, "models.json"), "w");
    fh.write(json.dumps(models));
    fh.close();
    os.environ["JACKAL_AGENT_DIR"] = own_dir;
    os.environ["PI_CODING_AGENT_DIR"] = pi_dir;
    try {
        assert "deepseek" not in hydrate_auth_environment();
        assert "DEEPSEEK_API_KEY" not in os.environ;
        assert "OPENAI_COMPAT_BASE" not in os.environ;
        shutil.copy(os.path.join(pi_dir, "models.json"), os.path.join(own_dir, "models.json"));
        hydrate_auth_environment();
        assert os.environ.get("OPENAI_COMPAT_BASE") == "http://127.0.0.1:9/v1";
    } finally {
        for name in names {
            os.environ.pop(name, None);
            if name in saved {
                os.environ[name] = saved[name];
            }
        }
        shutil.rmtree(own_dir, ignore_errors=True);
        shutil.rmtree(pi_dir, ignore_errors=True);
    }
}
