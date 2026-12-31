
import from .sync { start_session_thread, join_thread }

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

test "jac_check and jac_format register as tools" {
    reg = default_registry();
    names = [spec.name for spec in tool_specs()];
    assert "jac_check" in names;
    assert "jac_format" in names;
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
        os.symlink(tmp, "outside");
        os.symlink(sandbox, "inside");
        assert resolve_path("inside/new") == f"{sandbox}/inside/new";
        for bad in ["..", "../escape.txt", "../../etc/passwd", "/etc/passwd", "/tmp", "outside/new", "outside/../new"] {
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
        os.symlink(tmp, f"{skill_dir}/escape");
        try {
            resolve_path(f"{skill_dir}/escape/private");
            assert False, "skill directory links cannot grant access to unrelated files";
        } except ValueError {}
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

test "hashline read anchors drive atomic multi-file edits preserving CRLF and mode" {
    tmp = tempfile.mkdtemp();
    try {
        a = os.path.join(tmp, "a.txt");
        b = os.path.join(tmp, "b.sh");
        with open(a, "w", newline="") as f {
            f.write("one\r\ntwo\r\nthree\r\n");
        }
        with open(b, "w") as f {
            f.write("x\ny");
        }
        os.chmod(b, 0o750);
        view = read_file(a, 2, 1, True);
        rows = view.split("\n");
        assert rows[0].startswith(f"[{a}#"), view;
        assert len(rows) == 2 and rows[1].startswith("2:") and rows[1].endswith("|two"), view;
        anchor = rows[1].split("|")[0];
        tag = rows[0].split("#")[1].rstrip("]");
        b_last = read_file(b, 0, 0, True).split("\n")[2].split("|")[0];
        out = edit_lines(
            [
                {"path": a, "tag": tag, "edits": [{"start": anchor, "text": "TWO\n2b"}, {"after": "0", "text": "zero"}]},
                {"path": b, "edits": [{"start": b_last, "text": "Y"}]},
            ]
        );
        assert not out.startswith("ERROR"), out;
        with open(a, "r", newline="") as f {
            assert f.read() == "zero\r\none\r\nTWO\r\n2b\r\nthree\r\n";
        }
        with open(b, "r", newline="") as f {
            assert f.read() == "x\nY";
        }
        assert os.stat(b).st_mode & 0o777 == 0o750;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "edit_lines rejects stale anchors, tags, and overlaps without writing anything" {
    tmp = tempfile.mkdtemp();
    try {
        a = os.path.join(tmp, "a.txt");
        b = os.path.join(tmp, "b.txt");
        with open(a, "w") as f {
            f.write("alpha\nbeta\n");
        }
        with open(b, "w") as f {
            f.write("gamma\n");
        }
        good = read_file(a, 0, 0, True).split("\n")[1].split("|")[0];
        stale = edit_lines(
            [
                {"path": a, "edits": [{"start": good, "text": "ALPHA"}]},
                {"path": b, "edits": [{"start": "1:" + ("00" if _line_hash("gamma") != "00" else "11"), "text": "G"}]},
            ]
        );
        assert stale.startswith("ERROR:") and "stale anchor" in stale and "1:" in stale, stale;
        bad_tag = edit_lines([{"path": a, "tag": "#0000" if _file_tag("alpha\nbeta\n") != "0000" else "FFFF", "edits": [{"start": good, "text": "A"}]}]);
        assert "stale tag" in bad_tag, bad_tag;
        overlap = edit_lines([{"path": a, "edits": [{"start": good, "text": "A"}, {"start": good, "text": "B"}]}]);
        assert "overlap" in overlap, overlap;
        with open(a) as f {
            assert f.read() == "alpha\nbeta\n";
        }
        with open(b) as f {
            assert f.read() == "gamma\n";
        }
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "read_file ranges report continuation and keep plain reads unchanged" {
    tmp = tempfile.mkdtemp();
    try {
        p = os.path.join(tmp, "n.txt");
        with open(p, "w") as f {
            f.write("1\n2\n3\n4\n");
        }
        assert read_file(p) == "1\n2\n3\n4\n";
        assert read_file(p, 2, 2) == "2\n3";
        assert read_file(p, 3) == "3\n4";
        assert read_file(p, 9).startswith("ERROR: offset 9");
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "atomic_replace_files checks whole-file preconditions, creates, and rolls back" {
    tmp = tempfile.mkdtemp();
    try {
        a = os.path.join(tmp, "a.txt");
        made = os.path.join(tmp, "sub", "new.txt");
        with open(a, "w") as f {
            f.write("old\n");
        }
        os.chmod(a, 0o640);
        stale = atomic_replace_files(
            [{"path": made, "old_text": "", "new_text": "n"}, {"path": a, "old_text": "other\n", "new_text": "x"}]
        );
        assert stale.startswith("ERROR:") and "changed since" in stale, stale;
        assert not os.path.exists(made);
        ok = atomic_replace_files(
            [{"path": a, "old_text": "old\n", "new_text": "new\n"}, {"path": made, "old_text": "", "new_text": "n"}]
        );
        assert ok.startswith("Replaced 2"), ok;
        with open(a) as f {
            assert f.read() == "new\n";
        }
        assert os.stat(a).st_mode & 0o777 == 0o640;
        os.makedirs(os.path.join(tmp, "dir"));
        rolled = atomic_replace_files(
            [{"path": a, "old_text": "new\n", "new_text": "newer\n"}, {"path": os.path.join(tmp, "dir"), "old_text": "", "new_text": "z"}]
        );
        assert rolled.startswith("ERROR:"), rolled;
        with open(a) as f {
            assert f.read() == "new\n";
        }
        assert atomic_replace_files([{"path": a, "old_text": "new\n", "new_text": "new\n"}]) == "No changes";
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "line edits refuse paths outside the sandbox even when skill reads are allowed" {
    sandbox = tempfile.mkdtemp();
    outside = tempfile.mkdtemp();
    old = os.environ.get("JACKAL_SANDBOX_ROOT");
    try {
        target = os.path.join(outside, "s.md");
        with open(target, "w") as f {
            f.write("keep\n");
        }
        os.environ["JACKAL_SANDBOX_ROOT"] = sandbox;
        set_skill_read_allowlist([target], []);
        anchor = read_file(target, 0, 0, True).split("\n")[1].split("|")[0];
        out = edit_lines([{"path": target, "edits": [{"start": anchor, "text": "x"}]}]);
        assert out.startswith("ERROR:") and "escapes" in out, out;
        rep = atomic_replace_files([{"path": target, "old_text": "keep\n", "new_text": "x"}]);
        assert rep.startswith("ERROR:") and "escapes" in rep, rep;
        with open(target) as f {
            assert f.read() == "keep\n";
        }
    } finally {
        clear_skill_read_allowlist();
        if old is None {
            os.environ.pop("JACKAL_SANDBOX_ROOT", None);
        } else {
            os.environ["JACKAL_SANDBOX_ROOT"] = old;
        }
        shutil.rmtree(sandbox, ignore_errors=True);
        shutil.rmtree(outside, ignore_errors=True);
    }
}

test "tool workspace scopes files and child cwd without changing other threads" {
    tmp = tempfile.mkdtemp();
    cwd = os.getcwd();
    previous = set_tool_workspace(tmp);
    try {
        write_file("scoped.txt", "local");
        assert read_file("scoped.txt") == "local";
        assert os.path.isfile(os.path.join(tmp, "scoped.txt"));
        assert run_command("pwd") == "exit=0\n" + os.path.realpath(tmp);
        assert os.getcwd() == cwd;
        observed: list[str] = [];
        def observe {
            observed.append(get_tool_workspace());
        }
        join_thread(start_session_thread(observe));
        assert observed == [""];
    } finally {
        set_tool_workspace(previous);
        shutil.rmtree(tmp);
    }
    assert get_tool_workspace() == previous;
}

test "workspace blocks traversal, skill exemptions and symlink escapes including grep" {
    tmp = tempfile.mkdtemp();
    scope = os.path.join(tmp, "scope");
    os.mkdir(scope);
    outside = os.path.join(tmp, "outside");
    with open(outside, "w") as f {
        f.write("secret");
    }
    os.symlink(outside, os.path.join(scope, "link"));
    previous = set_tool_workspace(scope);
    try {
        set_skill_read_allowlist([outside], []);
        for path in ["../outside", outside, "link"] {
            try {
                read_file(path);
                assert False, "unexpected workspace read";
            } except ValueError as exc {
                assert "escapes" in str(exc);
            }
            try {
                write_file(path, "changed");
                assert False, "unexpected workspace write";
            } except ValueError as exc {
                assert "escapes" in str(exc);
            }
        }
        assert "secret" not in content_grep("secret");
        with open(outside) as f {
            assert f.read() == "secret";
        }
    } finally {
        clear_skill_read_allowlist();
        set_tool_workspace(previous);
        shutil.rmtree(tmp);
    }
}

test "huge command output keeps head and failing tail and spills the rest to a scoped file" {
    tmp = tempfile.mkdtemp();
    scope = os.path.join(tmp, "scope");
    other = os.path.join(tmp, "other");
    os.mkdir(scope);
    os.mkdir(other);
    rows = MAX_TOOL_OUTPUT // 3;
    previous = set_tool_workspace(scope);
    try {
        out = run_command(f"yes filler | head -n {rows}; echo 'FATAL: boom' >&2; exit 3");
        assert out.startswith("exit=3\nfiller\n");
        assert out.endswith("filler\nFATAL: boom");
        assert len(out) < MAX_TOOL_OUTPUT + 512;
        found = re.search(r"saved to (\S+);", out);
        assert found is not None;
        path = found.group(1);
        assert f"{rows + 1} lines" in out;
        assert read_file(path, rows + 1) == "FATAL: boom";
        assert read_file(path, 1, 1) == "filler";
        try {
            write_file(path, "changed");
            assert False, "spill file must be read-only";
        } except ValueError as exc {
            assert "read-only" in str(exc);
        }
        set_tool_workspace(other);
        try {
            read_file(path);
            assert False, "spill leaked into another workspace";
        } except ValueError as exc {
            assert "escapes" in str(exc);
        }
    } finally {
        set_tool_workspace(previous);
        shutil.rmtree(tmp);
    }
}

test "plain read truncation carries a continuation offset" {
    tmp = tempfile.mkdtemp();
    try {
        p = os.path.join(tmp, "long.txt");
        with open(p, "w") as f {
            f.write("\n".join([str(i) for i in range(1, READ_LINE_CAP + 11)]));
        }
        out = read_file(p).split("\n");
        assert len(out) == READ_LINE_CAP + 1;
        assert out[-2] == str(READ_LINE_CAP);
        assert out[-1] == f"... [truncated; continue with offset={READ_LINE_CAP + 1}]";
        assert read_file(p, READ_LINE_CAP + 1, 1) == str(READ_LINE_CAP + 1);
    } finally {
        shutil.rmtree(tmp);
    }
}
