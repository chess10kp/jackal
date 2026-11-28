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

test "pi settings supply the default model and models.json endpoint" {
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-piset-");
    try {
        os.environ["PI_CODING_AGENT_DIR"] = os.path.join(tmp, "pi");
        os.environ["JACKAL_AGENT_DIR"] = os.path.join(tmp, "jackal");
        assert pi_default_model() == "", "no settings means no pi default";
        assert pi_models_openai_base() == "";
        _put(os.path.join(tmp, "pi", "settings.json"), {
            "defaultProvider": "deepseek",
            "defaultModel": "deepseek-reasoner",
        });
        _put(os.path.join(tmp, "pi", "models.json"), {
            "providers": {"openai": {"baseUrl": "http://127.0.0.1:8080/v1/"}},
        });
        assert pi_default_model() == "deepseek/deepseek-reasoner", pi_default_model();
        assert pi_models_openai_base() == "http://127.0.0.1:8080/v1", pi_models_openai_base();
        suggested = pi_suggested_model();
        assert suggested == "deepseek/deepseek-reasoner", suggested;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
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
