import os;
import tempfile;
import shutil;

test "workspace facts stay on the wire and scoped execution memory expires" {
    tmp = tempfile.mkdtemp();
    keys = ["JACKAL_AGENT_DIR", "JACKAL_SANDBOX_ROOT", "JACKAL_PREFLIGHT", "PYTEST_ADDOPTS"];
    old: dict[str, any] = {k: os.environ.get(k) for k in keys};
    try {
        os.environ["JACKAL_AGENT_DIR"] = tmp;
        os.environ["JACKAL_SANDBOX_ROOT"] = tmp;
        os.environ["JACKAL_PREFLIGHT"] = "1";
        os.environ["PYTEST_ADDOPTS"] = "-x --maxfail=1 -n0";
        messages: list[dict[str, any]] = [{"role": "user", "content": "Fix a.py"}];
        assert preflight_context(tmp, messages) == "";
        for name in ["pytest.ini", "a.py", "test_a.py"] {
            with open(os.path.join(tmp, name), "w") as fh { fh.write("private contents"); }
        }
        packet = preflight_context(tmp, messages);
        assert "test_a.py" in packet and "private" not in packet;
        assert "PYTEST_ADDOPTS='-x --maxfail=1'" in packet;
        messages.append({"role": "assistant", "content": "working"});
        wire = with_preflight(messages, packet);
        assert wire[0]["content"] == packet and wire[1]["content"] == "Fix a.py";
        assert len(messages) == 2 and messages[0]["content"] == "Fix a.py";
        messages.pop();
        observe_command(tmp, "python3 -m pytest test_a.py; echo private", 0, "");
        assert not os.path.exists(_record_path(tmp));
        observe_command(tmp, "python3 -m pytest test_a.py", 4, "unrecognized arguments: -n0");
        assert "previously rejected" in preflight_context(tmp, messages);
        observe_command(tmp, "python3 -m pytest private.py", 0, "private output");
        assert "successfully here: python3 -m pytest" in preflight_context(tmp, messages);
        with open(_record_path(tmp)) as fh { assert "private" not in fh.read(); }
        os.environ["PYTEST_ADDOPTS"] = "-n0 --token=private";
        changed = preflight_context(tmp, messages);
        assert "private" not in changed and "successfully" not in changed;
        os.environ["PYTEST_ADDOPTS"] = "-x --maxfail=1 -n0";
        with open(os.path.join(tmp, "pytest.ini"), "a") as fh { fh.write("changed"); }
        assert "successfully" not in preflight_context(tmp, messages);
        os.environ["JACKAL_PREFLIGHT"] = "0";
        observe_command(tmp, "python3 -m pytest", 0, "");
        assert preflight_context(tmp, messages) == "";
        os.environ["JACKAL_PREFLIGHT"] = "1";
        assert "successfully" not in preflight_context(tmp, messages);
        os.environ["JACKAL_SANDBOX_ROOT"] = os.path.join(tmp, "other");
        assert preflight_context(tmp, messages) == "";
    } finally {
        for k in keys {
            if old[k] is None { os.environ.pop(k, None); }
            else { os.environ[k] = old[k]; }
        }
        shutil.rmtree(tmp);
    }
}
