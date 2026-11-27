import from .modes { is_tool_blocked }

test "glob finds files and skips generated directories" {
    tmp = tempfile.mkdtemp();
    try {
        os.makedirs(os.path.join(tmp, "src"));
        os.makedirs(os.path.join(tmp, "node_modules"));
        with open(os.path.join(tmp, "src", "one.jac"), "w") as f {
            f.write("one");
        }
        with open(os.path.join(tmp, "node_modules", "hidden.jac"), "w") as f {
            f.write("skip");
        }
        found = file_glob("**/*.jac", tmp);
        assert "src/one.jac" in found;
        assert "hidden.jac" not in found;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "grep finds literal and regex matches with a cap" {
    tmp = tempfile.mkdtemp();
    try {
        with open(os.path.join(tmp, "notes.txt"), "w") as f {
            f.write("needle one\nneedle two\nneedle three\n");
        }
        literal = content_grep("needle", tmp, False, 2);
        assert "notes.txt:1:needle one" in literal;
        assert "notes.txt:2:needle two" in literal;
        assert "truncated at 2 matches" in literal;
        regex = content_grep("needle [ot]wo", tmp, True);
        assert "notes.txt:2:needle two" in regex;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "jac_check and jac_format register with correct read-only blocking" {
    reg = default_registry();
    names = [spec.name for spec in tool_specs()];
    assert "jac_check" in names;
    assert "jac_format" in names;
    assert is_tool_blocked("plan", "jac_format") is True;
    assert is_tool_blocked("ask", "jac_format") is True;
    assert is_tool_blocked("normal", "jac_format") is False;
    assert is_tool_blocked("plan", "jac_check") is False;
}

test "jac_check happy path formats real CLI output" {
    if shutil.which("jac") is None {
        return;
    }
    tmp = tempfile.mkdtemp();
    try {
        target = os.path.join(tmp, "probe.jac");
        with open(target, "w") as f {
            f.write("");
        }
        out = jac_check(target);
        assert out.startswith("jac check "), str(out);
        assert " -> " in out;
        first_line = out.split("\n")[0];
        assert "ok" in first_line or "failed" in first_line;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "jac_check and jac_format reject missing paths without spawning" {
    res = jac_check("/nonexistent/jackal/path.jac");
    assert res.startswith("ERROR:");
    fmt = jac_format("/nonexistent/jackal/path.jac");
    assert fmt.startswith("ERROR:");
}

test "JACKAL_SANDBOX_ROOT contains tools inside the root" {
    tmp: str = tempfile.mkdtemp();
    sandbox: str = f"{tmp}/sandbox";
    os.makedirs(sandbox);
    cwd = os.getcwd();
    old = os.environ.get("JACKAL_SANDBOX_ROOT");
    try {
        os.chdir(sandbox);
        os.environ["JACKAL_SANDBOX_ROOT"] = sandbox;
        assert resolve_path("a.txt") == f"{sandbox}/a.txt";
        assert resolve_path(f"{sandbox}/c.txt") == f"{sandbox}/c.txt";
        assert resolve_path("sub/../b.txt") == f"{sandbox}/sub/../b.txt";
        for bad in ["..", "../escape.txt", "../../etc/passwd", "/etc/passwd", "/tmp"] {
            try {
                resolve_path(bad);
                assert False, "expected rejection: " + bad;
            } except ValueError as exc {
                assert "JACKAL_SANDBOX_ROOT" in str(exc), str(exc);
            }
        }
    } finally {
        os.chdir(cwd);
        if old is None {
            os.environ.pop("JACKAL_SANDBOX_ROOT", None);
        } else {
            os.environ["JACKAL_SANDBOX_ROOT"] = old;
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "resolve_path keeps cwd semantics when no sandbox root is set" {
    tmp: str = tempfile.mkdtemp();
    cwd = os.getcwd();
    old = os.environ.get("JACKAL_SANDBOX_ROOT");
    try {
        os.chdir(tmp);
        os.environ.pop("JACKAL_SANDBOX_ROOT", None);
        assert resolve_path("a.txt") == f"{tmp}/a.txt";
        assert resolve_path("../x.txt") == f"{tmp}/../x.txt";
        assert resolve_path("/abs/x.txt") == "/abs/x.txt";
        try {
            resolve_path("");
            assert False, "empty path must raise";
        } except ValueError as exc {
            assert "empty" in str(exc), str(exc);
        }
    } finally {
        os.chdir(cwd);
        if old is not None {
            os.environ["JACKAL_SANDBOX_ROOT"] = old;
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "child jac processes never inherit JAC_HANDOFF" {
    old = os.environ.get("JAC_HANDOFF");
    try {
        os.environ["JAC_HANDOFF"] = "tcp://127.0.0.1:1";
        env = _jac_child_env();
        assert "JAC_HANDOFF" not in env, str(env.get("JAC_HANDOFF"));
        os.environ["JACKAL_PROBE_KEEP"] = "yes";
        env2 = _jac_child_env();
        assert env2.get("JACKAL_PROBE_KEEP") == "yes", str(env2.get("JACKAL_PROBE_KEEP"));
    } finally {
        os.environ.pop("JACKAL_PROBE_KEEP", None);
        if old is None {
            os.environ.pop("JAC_HANDOFF", None);
        } else {
            os.environ["JAC_HANDOFF"] = old;
        }
    }
}

test "run_command children do not inherit JAC_HANDOFF" {
    old = os.environ.get("JAC_HANDOFF");
    try {
        os.environ["JAC_HANDOFF"] = "tcp://127.0.0.1:1";
        out = run_command("printenv JAC_HANDOFF || echo ABSENT");
        assert "ABSENT" in out, str(out);
        assert "127.0.0.1:1" not in out, str(out);
    } finally {
        if old is None {
            os.environ.pop("JAC_HANDOFF", None);
        } else {
            os.environ["JAC_HANDOFF"] = old;
        }
    }
}

test "skill read allowlist opens registered skill files inside the sandbox guard" {
    tmp: str = tempfile.mkdtemp();
    sandbox: str = f"{tmp}/sandbox";
    skill_dir: str = f"{tmp}/skills/demo";
    os.makedirs(sandbox, exist_ok=True);
    os.makedirs(skill_dir, exist_ok=True);
    fh: any = open(f"{skill_dir}/SKILL.md", "w");
    fh.write("---\nname: demo\ndescription: Demo skill.\n---\n\nBody.\n");
    fh.close();
    cwd = os.getcwd();
    old = os.environ.get("JACKAL_SANDBOX_ROOT");
    try {
        os.chdir(sandbox);
        os.environ["JACKAL_SANDBOX_ROOT"] = sandbox;
        try {
            resolve_path(f"{skill_dir}/SKILL.md");
            assert False, "unregistered skill file must be rejected";
        } except ValueError {}
        set_skill_read_allowlist([f"{skill_dir}/SKILL.md"], [skill_dir + "/"]);
        assert resolve_path(f"{skill_dir}/SKILL.md") == f"{skill_dir}/SKILL.md";
        assert resolve_path(f"{skill_dir}/scripts/run.sh") == f"{skill_dir}/scripts/run.sh";
        try {
            resolve_path(f"{tmp}/skills/other/SKILL.md");
            assert False, "sibling skill dir must still be rejected";
        } except ValueError {}
        assert read_file(f"{skill_dir}/SKILL.md").startswith("---");
    } finally {
        clear_skill_read_allowlist();
        os.chdir(cwd);
        if old is None {
            os.environ.pop("JACKAL_SANDBOX_ROOT", None);
        } else {
            os.environ["JACKAL_SANDBOX_ROOT"] = old;
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}
