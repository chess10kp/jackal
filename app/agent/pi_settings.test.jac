import os;
import json;
import shutil;
import tempfile;

def _put(path: str, data: dict[str, any]) {
    os.makedirs(os.path.dirname(path), exist_ok=True);
    fh: any = open(path, "w", encoding="utf-8");
    fh.write(json.dumps(data));
    fh.close();
}

test "pi settings supply the default model only for a provider jackal is logged in to" {
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_key = os.environ.pop("DEEPSEEK_API_KEY", None);
    tmp = tempfile.mkdtemp(prefix="jackal-piset-");
    try {
        os.environ["PI_CODING_AGENT_DIR"] = os.path.join(tmp, "pi");
        os.environ["JACKAL_AGENT_DIR"] = os.path.join(tmp, "jackal");
        assert pi_default_model() == "", "no settings means no pi default";
        _put(os.path.join(tmp, "pi", "settings.json"), {
            "defaultProvider": "deepseek",
            "defaultModel": "deepseek-reasoner",
        });
        assert pi_default_model() == "", "no jackal credential for deepseek yet";
        _put(os.path.join(tmp, "jackal", "auth.json"), {
            "deepseek": {"type": "api_key", "key": "sk-own"},
        });
        assert pi_default_model() == "deepseek/deepseek-reasoner", pi_default_model();
        suggested = pi_suggested_model();
        assert suggested == "deepseek/deepseek-reasoner", suggested;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_key is not None {
            os.environ["DEEPSEEK_API_KEY"] = saved_key;
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
        if saved_jackal {
            os.environ["JACKAL_AGENT_DIR"] = saved_jackal;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
    }
}

test "a pi default on an unknown provider is ignored" {
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-piset2-");
    try {
        os.environ["PI_CODING_AGENT_DIR"] = tmp;
        _put(os.path.join(tmp, "settings.json"), {
            "defaultProvider": "cursor",
            "defaultModel": "cursor-small",
        });
        assert pi_default_model() == "", "cursor has no jackal route";
        suggested = pi_suggested_model();
        assert not suggested.startswith("cursor/"), suggested;
        assert "/" in suggested, suggested;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}
