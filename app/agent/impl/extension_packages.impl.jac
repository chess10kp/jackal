impl pi_extension_entry(path: str) -> str {
    if not path {
        return "";
    }
    if os.path.isfile(path) {
        for suffix in PI_EXTENSION_SUFFIXES {
            if path.endswith(str(suffix)) {
                return path;
            }
        }
        return "";
    }
    if not os.path.isdir(path) {
        return "";
    }
    try {
        pkg_path: str = os.path.join(path, "package.json");
        if os.path.isfile(pkg_path) {
            with open(pkg_path, "r", encoding="utf-8") as fh {
                pkg: any = json.load(fh);
            }
            if isinstance(pkg, dict) {
                main: any = pkg.get("main");
                if isinstance(main, str) and main {
                    cand: str = os.path.join(path, main);
                    if os.path.isfile(cand) {
                        return cand;
                    }
                }
                exports: any = pkg.get("exports");
                if isinstance(exports, str) and exports {
                    cand2: str = os.path.join(path, exports);
                    if os.path.isfile(cand2) {
                        return cand2;
                    }
                }
            }
        }
    } except Exception {}
    for name in PI_EXTENSION_ENTRIES {
        cand3: str = os.path.join(path, str(name));
        if os.path.isfile(cand3) {
            return cand3;
        }
    }
    return "";
}

impl _package_home -> str {
    agent_dir: str = os.environ.get("JACKAL_AGENT_DIR", "") or os.path.expanduser("~/.jackal");
    return os.path.abspath(os.path.join(agent_dir, "packages"));
}

impl _package_records -> dict[str, any] {
    home: str = _package_home();
    records: dict[str, any] = {};
    if not os.path.isdir(home) {
        return records;
    }
    for filename in sorted(os.listdir(home)) {
        if not filename.endswith(".json") or filename.startswith(".") {
            continue;
        }
        path: str = os.path.join(home, filename);
        try {
            with open(path, encoding="utf-8") as fh {
                data: any = json.load(fh);
            }
            if not isinstance(data, dict) {
                continue;
            }
            name: str = str(data.get("name", ""));
            if not re.fullmatch(PACKAGE_NAME, name) or filename != name.replace("/", "+") + ".json" {
                continue;
            }
            if not re.fullmatch(r"pkg-[a-z0-9_]+", str(data.get("directory", ""))) {
                continue;
            }
            if isinstance(data.get("entries"), list) and isinstance(data.get("source"), str) {
                records[name] = data;
            }
        } except (OSError, ValueError) {
            continue;
        }
    }
    return records;
}

impl _package_entries(path: str, manifest: dict[str, any]) -> list[str] {
    pi: any = manifest.get("pi", {});
    paths: any = pi.get("extensions") if isinstance(pi, dict) else None;
    if paths is None {
        paths = ["."];
    }
    if not isinstance(paths, list) or not paths {
        raise ValueError("Expected a non-empty pi.extensions array");
    }
    entries: list[str] = [];
    for item in paths {
        if not isinstance(item, str) or not item or os.path.isabs(item) {
            raise ValueError("Invalid extension path");
        }
        candidate: str = os.path.join(path, item);
        if not path_inside(path, candidate, True) {
            raise ValueError("Extension path leaves package");
        }
        target: str = pi_extension_entry(candidate);
        if not target or not path_inside(path, target) or not pi_extension_entry(target) {
            raise ValueError(f"Missing or unsafe JS/TS extension: {item}");
        }
        if target not in entries {
            entries.append(target);
        }
    }
    return entries;
}

impl _git_package(stage: str, source: str) -> str {
    parts: list[str] = source[4:].split("#", 1);
    url: str = parts[0];
    revision: str = parts[1] if len(parts) == 2 else "HEAD";
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._/-]*", revision) or ".." in revision or "//" in revision or revision.endswith(("/", ".", ".lock")) or "/." in revision or ".lock/" in revision {
        raise ValueError("Invalid Git ref");
    }
    if url.startswith("file:///") {
        url = url[7:];
    }
    local: bool = os.path.isabs(url);
    if re.search(r"[\x00-\x1f\x7f]", url) or (not local and not re.fullmatch(r"https://[A-Za-z0-9][A-Za-z0-9.-]*(?::[0-9]+)?/[A-Za-z0-9_./~-]+", url)) {
        raise ValueError("Invalid Git URL: use HTTPS or an absolute local repository path");
    }
    if local and not os.path.isdir(url) {
        raise ValueError("Missing local Git repository");
    }
    env: dict[str, str] = {k: v for (k, v) in os.environ.items() if not k.startswith("GIT_")};
    env["GIT_CONFIG_NOSYSTEM"] = "1";
    env["GIT_CONFIG_GLOBAL"] = os.devnull;
    env["GIT_TERMINAL_PROMPT"] = "0";
    env["GIT_ALLOW_PROTOCOL"] = "file" if local else "https";
    path: str = os.path.join(stage, "source");
    os.mkdir(path);
    git: list[str] = ["git", "-c", "core.hooksPath=" + os.devnull];
    for args in [
        ["init", "--quiet", "--template="],
        ["fetch", "--depth=1", "--no-tags", "--no-recurse-submodules", "--", url, revision],
        ["checkout", "--quiet", "--detach", "--no-recurse-submodules", "FETCH_HEAD"]
    ] {
        result: any = None;
        with released() {
            result = subprocess.run(git + args, cwd=path, env=env, capture_output=True, text=True, timeout=120);
        }
        if result.returncode != 0 {
            raise ValueError("Git " + args[0] + " failed: " + str(result.stderr).strip()[:500]);
        }
    }
    shutil.rmtree(os.path.join(path, ".git"));
    return os.path.basename(url.rstrip("/")).removesuffix(".git");
}

impl _stage_package(stage: str, source: str) -> dict[str, any] {
    name: str = "";
    fallback: str = os.path.basename(source);
    path: str = os.path.join(stage, "source");
    if source.startswith("npm:") {
        spec: str = source[4:];
        matched: any = re.fullmatch("(" + PACKAGE_NAME + r")(?:@[A-Za-z0-9][A-Za-z0-9.+_-]*)?", spec);
        if not matched {
            raise ValueError("Invalid npm package name or version");
        }
        name = str(matched.group(1));
        with open(os.path.join(stage, "package.json"), "w") as fh {
            fh.write("{\"private\":true}");
        }
        result: any = None;
        with released() {
            result = subprocess.run(
                ["npm", "install", "--prefix", stage, "--ignore-scripts", "--no-audit", "--no-fund", "--no-save", "--", spec],
                cwd=stage, capture_output=True, text=True, timeout=120
            );
        }
        if result.returncode != 0 {
            raise ValueError("npm install failed: " + str(result.stderr).strip()[:500]);
        }
        path = os.path.join(stage, "node_modules", name);
    } else {
        if source.startswith("git:") {
            fallback = _git_package(stage, source);
        } else {
            if not os.path.isabs(source) or not os.path.isdir(source) {
                raise ValueError(f"Not a package directory: {source}");
            }
            if path_inside(source, stage) {
                raise ValueError("Cannot install a directory containing the package store");
            }
            shutil.copytree(source, path, symlinks=True, ignore=shutil.ignore_patterns(".git"));
        }
        for (folder, dirs, files) in os.walk(path) {
            for child in dirs + files {
                if not path_inside(path, os.path.join(folder, child)) {
                    raise ValueError("Package contains an escaping symlink");
                }
            }
        }
    }
    if not path_inside(stage, path) or not os.path.isdir(path) {
        raise ValueError("Missing package directory");
    }
    manifest: any = {};
    metadata: str = os.path.join(path, "package.json");
    if os.path.isfile(metadata) {
        with open(metadata, encoding="utf-8") as fh {
            manifest = json.load(fh);
        }
    }
    if not isinstance(manifest, dict) {
        raise ValueError("Invalid package.json");
    }
    declared: str = str(manifest.get("name", fallback));
    if not re.fullmatch(PACKAGE_NAME, declared) or (name and name != declared) {
        raise ValueError("Invalid or mismatched package name");
    }
    entries: list[str] = [os.path.relpath(p, stage) for p in _package_entries(path, manifest)];
    return {"name": declared, "source": source, "directory": os.path.basename(stage), "entries": entries, "version": str(manifest.get("version", ""))};
}

impl _publish_package(data: dict[str, any], create: bool) {
    home: str = _package_home();
    name: str = data["name"];
    dest: str = os.path.join(home, name.replace("/", "+") + ".json");
    with tempfile.TemporaryDirectory(dir=home) as tmp {
        temp: str = os.path.join(tmp, "record");
        with open(temp, "w", encoding="utf-8") as fh {
            json.dump(data, fh);
        }
        if create {
            try {
                os.link(temp, dest);
            } except FileExistsError {
                raise ValueError(f"{name} already installed; use /package update {name}");
            }
        } else {
            os.replace(temp, dest);
        }
    }
}

impl _install_package(source: str, previous: any = None) -> str {
    home: str = _package_home();
    os.makedirs(home, mode=448, exist_ok=True);
    stage: str = tempfile.mkdtemp(prefix="pkg-", dir=home);
    published: bool = False;
    try {
        data: any = _stage_package(stage, source);
        name: str = str(data["name"]);
        if previous is not None and previous["name"] != name {
            raise ValueError("Package name changed during update");
        }
        data["enabled"] = previous is None or previous.get("enabled", True) is True;
        _publish_package(data, previous is None);
        published = True;
        if previous is None {
            return f"Installed {name}. Restart Jackal to load changes.";
        }
        shutil.rmtree(os.path.join(home, previous["directory"]), ignore_errors=True);
        return f"Updated {name}. Restart Jackal to load changes.";
    } finally {
        if not published {
            shutil.rmtree(stage, ignore_errors=True);
        }
    }
}

impl installed_package_decls -> list[ExtensionDecl] {
    found: list[ExtensionDecl] = [];
    home: str = _package_home();
    try {
        records: dict[str, any] = _package_records();
    } except OSError {
        return found;
    }
    for (name, data) in records.items() {
        base: str = os.path.join(home, data["directory"]);
        if data.get("enabled", True) is not True or os.path.islink(base) {
            continue;
        }
        for (idx, rel) in enumerate(data["entries"]) {
            path: str = os.path.join(base, str(rel));
            if path_inside(base, path) and os.path.isfile(path) and pi_extension_entry(path) {
                ident: str = name if idx == 0 else f"{name}:{idx}";
                found.append(ExtensionDecl(id=ident, path=path, runtime="node", activation="sidecar", project=False));
            }
        }
    }
    return found;
}

impl package_command(cwd: str, command: str) -> str {
    try {
        args: list[str] = shlex.split(command);
        if args and args[0] == "/package" {
            args = args[1:];
        }
        if not args or len(args) > 2 {
            return PACKAGE_USAGE;
        }
        action: str = args[0];
        arg: str = args[1] if len(args) == 2 else "";
        if action == "install" and arg {
            if not arg.startswith(("npm:", "git:")) {
                arg = os.path.realpath(os.path.join(cwd, os.path.expanduser(arg)));
            }
            return _install_package(arg);
        }
        records: dict[str, any] = _package_records();
        if action == "list" and not arg {
            rows: list[str] = [];
            for (name, data) in records.items() {
                state: str = "enabled" if data.get("enabled", True) is True else "disabled";
                rows.append(name + " " + str(data.get("version", "")) + f" [{state}] — " + str(data["source"]));
            }
            return "\n".join(rows) or "No installed packages.";
        }
        if action not in ["remove", "update", "enable", "disable"] or (action != "update" and not arg) {
            return PACKAGE_USAGE;
        }
        if arg and arg not in records {
            return f"Package not installed: {arg}";
        }
        if action in ["enable", "disable"] {
            records[arg]["enabled"] = action == "enable";
            _publish_package(records[arg], False);
            return action.capitalize() + f"d {arg}. Restart Jackal to apply changes.";
        }
        if action == "remove" {
            home: str = _package_home();
            os.unlink(os.path.join(home, arg.replace("/", "+") + ".json"));
            shutil.rmtree(os.path.join(home, records[arg]["directory"]), ignore_errors=True);
            return f"Removed {arg}. Restart Jackal to unload changes.";
        }
        messages: list[str] = [];
        for (key, old) in records.items() {
            if not arg or arg == key {
                messages.append(_install_package(str(old["source"]), old));
            }
        }
        return "\n".join(messages) or "No installed packages.";
    } except (OSError, ValueError, subprocess.SubprocessError) as exc {
        return "Package error: " + str(exc);
    }
}
