import os;
import json;
import shutil;
import tempfile;

test "the startup model is the first provider jackal has a credential for" {
    names = ["JACKAL_AGENT_DIR", "DEEPSEEK_API_KEY", "ZAI_API_KEY", "ANTHROPIC_API_KEY",
        "OPENAI_API_KEY", "OPENROUTER_API_KEY", "JACKAL_ENABLE_OPENROUTER"];
    saved: dict[str, any] = {};
    for name in names {
        saved[name] = os.environ.pop(name, None);
    }
    tmp = tempfile.mkdtemp(prefix="jackal-default-model-");
    try {
        os.environ["JACKAL_AGENT_DIR"] = tmp;
        assert suggested_model() == "openai/gpt-6-sol", suggested_model();
        with open(os.path.join(tmp, "auth.json"), "w") as fh {
            json.dump({"deepseek": {"type": "api_key", "key": "sk-own"}}, fh);
        }
        assert suggested_model().startswith("deepseek/"), suggested_model();
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        for name in names {
            os.environ.pop(name, None);
            if saved[name] is not None {
                os.environ[name] = str(saved[name]);
            }
        }
    }
}
