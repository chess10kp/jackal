import json;
import shutil;
import tempfile;

test "native job tools act on the bound session context" {
    tmp_dir = os.path.realpath(tempfile.mkdtemp(prefix="jackal-native-tools-"));
    try {
        ctx = AgentContext(cwd=tmp_dir, session_id="sess_native");
        reg = native_tools(ctx);
        assert ctx.registry is reg;
        job = get_tool(reg, "job");
        background = get_tool(reg, "background_command");
        assert job is not None and background is not None;
        assert background.handler({"cmd": "  "}) == "ERROR: cmd is required";
        assert job.handler({"action": "status"}) == "ERROR: job_id is required";
        assert job.handler({"action": "wait", "job_id": "x", "timeout_secs": 0}).startswith("ERROR: timeout_secs");
        assert job.handler({"action": "bogus", "job_id": "x"}) == "ERROR: unknown job action bogus";
        assert json.loads(job.handler({"action": "status", "job_id": "job-missing"}))["error"] == "unknown job";
        started: str = background.handler({"cmd": "pwd", "timeout_secs": 10});
        view = json.loads(job.handler({"action": "wait", "job_id": started, "timeout_secs": 10}));
        assert view["status"] == "done" and view["result"].strip() == tmp_dir;
    } finally {
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}
