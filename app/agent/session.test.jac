import os;
import json;
import tempfile;

test "session_boot registers native tools and session_dispose releases them" {
    session_dispose();
    session_boot("t-boot", tempfile.mkdtemp());
    assert plugins.session_id == "t-boot";
    assert get_tool(plugins.reg, "run_command") is not None;
    session_dispose();
    assert plugins.reg is None;
}

test "set_model refuses when provider credential is missing" {
    session_dispose();
    session_boot("t-model-refusal", tempfile.mkdtemp());
    assert set_model("mock") == "mock";
    saved: any = os.environ.pop("OPENROUTER_API_KEY", None);
    try {
        out = set_model("openrouter/anthropic/claude-sonnet-5");
        assert "OPENROUTER_API_KEY" in out;
        assert get_model() == "mock";
        assert model_preferences().get("last") == "mock";
    } finally {
        if saved is not None {
            os.environ["OPENROUTER_API_KEY"] = str(saved);
        }
    }
    assert set_model("mock") == "mock";
    session_dispose();
}

test "set_model persists per-provider last-model prefs to .jackal" {
    tmp = tempfile.mkdtemp();
    session_dispose();
    session_boot("t-model-prefs", tmp);
    assert set_model("mock") == "mock";
    path = os.path.join(tmp, ".jackal", "model_prefs.json");
    assert os.path.isfile(path);
    with open(path, "r") as fh {
        raw = json.load(fh);
    }
    assert raw.get("last") == "mock";
    assert raw.get("mock") == "mock";
    assert model_preferences().get("last") == "mock";
    session_dispose();
}
