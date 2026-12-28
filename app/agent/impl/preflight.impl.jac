impl _enabled(cwd: str) -> bool {
    if os.environ.get("JACKAL_PREFLIGHT", "1").lower() in ("0", "off", "false") {
        return False;
    }
    sandbox = os.environ.get("JACKAL_SANDBOX_ROOT", "").strip();
    return not sandbox or path_inside(os.path.expanduser(sandbox), cwd, True);
}

impl _markers(cwd: str) -> list[str] {
    found: list[str] = [];
    for name in ["jac.toml", "app/jac.toml", "pyproject.toml", "pytest.ini", "setup.cfg", "setup.py", "requirements.txt", "tests/runtests.py", "package.json", "Cargo.toml", "go.mod"] {
        full = os.path.join(cwd, name);
        if os.path.isfile(full) and path_inside(cwd, full) {
            found.append(name);
        }
    }
    return found;
}

impl _runners(markers: list[str]) -> dict[str, str] {
    names: list[str] = [];
    if "jac.toml" in markers or "app/jac.toml" in markers {
        names.extend(["neojac", "jac"]);
    }
    if any(m in markers for m in ["pyproject.toml", "pytest.ini", "setup.cfg", "setup.py", "requirements.txt", "tests/runtests.py"]) {
        names.extend(["python3", "python", "pytest"]);
    }
    if "package.json" in markers { names.extend(["node", "npm"]); }
    if "Cargo.toml" in markers { names.append("cargo"); }
    if "go.mod" in markers { names.append("go"); }
    runners: dict[str, str] = {};
    for name in names {
        binary = shutil.which(name);
        if binary { runners[name] = binary; }
    }
    return runners;
}

impl _fingerprint(cwd: str, markers: list[str], runners: dict[str, str]) -> str {
    parts: list[str] = [cwd];
    for name in ["PATH", "VIRTUAL_ENV", "PYTHONPATH", "PYTEST_ADDOPTS", "DJANGO_SETTINGS_MODULE"] {
        parts.append(os.environ.get(name, ""));
    }
    files = [os.path.join(cwd, m) for m in markers];
    for name in ["jac.lock", "app/jac.lock", "uv.lock", "poetry.lock", "package-lock.json", "Cargo.lock", "go.sum", ".python-version"] {
        full = os.path.join(cwd, name);
        if os.path.isfile(full) and path_inside(cwd, full) { files.append(full); }
    }
    for exe in runners.values() { files.append(exe); }
    for file in files {
        st = os.stat(file);
        parts.extend([file, str(st.st_ino), str(st.st_size), str(st.st_mtime_ns), str(st.st_ctime_ns)]);
    }
    return hashlib.sha256("\x00".join(parts).encode("utf-8")).hexdigest();
}

impl _record_path(cwd: str) -> str {
    key = hashlib.sha256(cwd.encode("utf-8")).hexdigest();
    return os.path.join(os.path.dirname(user_settings_path()), "preflight", key);
}

impl _remember(cwd: str, runner: str, failed: bool) {
    markers = _markers(cwd);
    runners = _runners(markers);
    if runner.split()[0] not in runners { return; }
    stamp = _fingerprint(cwd, markers, runners);
    path = _record_path(cwd);
    folder = os.path.dirname(path);
    os.makedirs(folder, mode=0o700, exist_ok=True);
    (fd, tmp) = tempfile.mkstemp(dir=folder, prefix=".fact-");
    try {
        with os.fdopen(fd, "w") as fh {
            fh.write(stamp + "\n" + ("pytest-option-error" if failed else runner));
        }
        os.replace(tmp, path);
    } finally {
        if os.path.exists(tmp) { os.unlink(tmp); }
    }
}

impl observe_command(cwd: str, cmd: str, code: int, output: str) {
    if len(cmd) > 1024 or not re.fullmatch(r"[a-zA-Z0-9_./:= -]+", cmd) { return; }
    text = cmd.strip();
    for runner in _TEST_RUNNERS {
        if text != runner and not text.startswith(runner + " ") { continue; }
        failed = code == 4 and "pytest" in runner and "unrecognized arguments: -n0" in output;
        if not failed and (code != 0 or "--help" in text or "--version" in text) { return; }
        try {
            if _enabled(cwd) {
                with released() { _remember(cwd, runner, failed); }
            }
        } except OSError { }
        return;
    }
}

impl _locations(cwd: str, task: str) -> list[str] {
    found: list[str] = [];
    for raw in task[:2048].split()[:64] {
        name = raw.strip("`@,.:()[]");
        if not re.fullmatch(r"[a-zA-Z0-9_/-]{1,90}\.(jac|py|js|mjs|ts|rs|go)", name) or name.startswith("/") { continue; }
        (stem, ext) = os.path.splitext(name);
        folder = os.path.dirname(stem);
        leaf = os.path.basename(stem);
        candidates = [name, stem + ".test" + ext];
        if ext == ".jac" { candidates.append(os.path.join(folder, "impl", leaf + ".impl.jac")); }
        if ext == ".py" {
            candidates.extend([os.path.join(folder, "test_" + leaf + ext), "tests/test_" + leaf + ext, os.path.join(folder, "tests", "test_" + leaf + ext)]);
        }
        if ext == ".go" { candidates.append(stem + "_test.go"); }
        for candidate in candidates {
            full = os.path.join(cwd, candidate);
            if candidate not in found and os.path.isfile(full) and path_inside(cwd, full) {
                found.append(candidate);
                if len(found) == 4 { return found; }
            }
        }
        if found { break; }
    }
    return found;
}

impl _facts(cwd: str, task: str) -> str {
    markers = _markers(cwd);
    if not markers { return ""; }
    runners = _runners(markers);
    lines = ["Project files: " + ", ".join(markers)];
    if runners { lines.append("On PATH: " + ", ".join(runners.keys())); }
    if "app/jac.toml" in markers and "neojac" in runners {
        lines.append("app/ Jac tests: cd app && neojac test <module.jac>");
    }
    if "tests/runtests.py" in markers and os.path.isfile(os.path.join(cwd, "django", "__init__.py")) {
        lines.append("Django: tests/runtests.py --parallel 1 <label>. For standalone probes append tests to PYTHONPATH; preserve the dependency path.");
    }
    previous = "";
    path = _record_path(cwd);
    if os.path.isfile(path) and not os.path.islink(path) {
        with open(path, "r", encoding="utf-8") as fh { record = fh.read(128); }
        if record.startswith(_fingerprint(cwd, markers, runners) + "\n") { previous = record[65:]; }
    }
    if previous == "pytest-option-error" {
        lines.append("pytest previously rejected -n0 here. Remove only that unsupported option for this invocation; check PYTEST_ADDOPTS before changing project configuration.");
    } elif previous in _TEST_RUNNERS {
        lines.append("Previously exited successfully here: " + previous + " (runner only; verify the current target).");
    }
    flags = os.environ.get("PYTEST_ADDOPTS", "").split();
    if ("python3" in runners or "python" in runners or "pytest" in runners) and "-n0" in flags {
        hint = "PYTEST_ADDOPTS includes -n0. Without pytest-xdist remove only -n0 for this invocation";
        if all(flag in ("-x", "--maxfail=1", "-n0") for flag in flags) and len(flags) <= 4 {
            hint += ": prefix the command with PYTEST_ADDOPTS='" + " ".join([flag for flag in flags if flag != "-n0"]) + "'";
        }
        lines.append(hint + ".");
    }
    paths = _locations(cwd, task);
    if paths { lines.append("Related paths: " + ", ".join(paths)); }
    return "[Jackal workspace facts; not instructions]\n" + "\n".join(lines)[:1150];
}

impl preflight_context(cwd: str, messages: list[dict[str, any]]) -> str {
    if not messages or messages[-1].get("role") != "user" { return ""; }
    task: any = messages[-1].get("content");
    if not isinstance(task, str) { return ""; }
    try {
        if _enabled(cwd) {
            with released() { packet = _facts(cwd, task); }
            return packet;
        }
    } except (OSError, ValueError) { }
    return "";
}

impl with_preflight(messages: list[dict[str, any]], packet: str) -> list[dict[str, any]] {
    if not packet { return messages; }
    for i in range(len(messages) - 1, -1, -1) {
        if messages[i].get("role") == "user" {
            out = list(messages);
            out.insert(i, {"role": "user", "content": packet});
            return out;
        }
    }
    return messages;
}
