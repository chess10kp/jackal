test "invalid permission rules fail closed even alongside an allow" {
    for raw in [
        {"rules": [{"action": "allow", "tool": "*"}, {"action": "deny", "tool": "read_file", "arg": {"path": "secret"}}]},
        {"rules": [{"action": "ask", "tool": "*", "args": {"cmd": ["*"]}}]},
        {"default": "permit"},
    ] {
        policy = _parse_permissions(raw);
        assert "permission denied" in permission_error(policy, "read_file", {"path": "secret"});
        assert "ERROR" in permissions_summary(policy);
    }
}

test "command permissions require every specified argument and explicit consent" {
    policy = _parse_permissions({"default": "deny", "rules": [
        {"tool": "run_command", "args": {"cmd": "git status", "timeout_secs": "10"}, "action": "ask"},
    ]});
    def _yes(name: str, args: dict[str, any]) -> bool {
        return True;
    }
    def _broken(name: str, args: dict[str, any]) -> bool {
        raise ValueError("cancelled");
    }
    args: dict[str, any] = {"cmd": "git status", "timeout_secs": 10};
    assert permission_error(policy, "run_command", args, _yes) == "";
    assert "permission denied" in permission_error(policy, "run_command", args, _broken);
    assert "permission denied" in permission_error(policy, "run_command", {"cmd": "git status"}, _yes);
    args["cmd"] = "git status; echo extra";
    assert "permission denied" in permission_error(policy, "run_command", args, _yes);
}
