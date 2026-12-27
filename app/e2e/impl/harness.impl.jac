impl app_dir -> str {
    cur_dir: str = os.environ.get("JACKAL_ROOT", "") or os.getcwd();
    for _ in range(4) {
        for candidate in [cur_dir, os.path.join(cur_dir, "app")] {
            if os.path.isfile(os.path.join(candidate, "tui", "shell.jac")) {
                return os.path.abspath(candidate);
            }
        }
        cur_dir = os.path.dirname(cur_dir);
    }
    raise RuntimeError("e2e: cannot locate app/tui/shell.jac (set JACKAL_ROOT)");
}

impl jac_bin -> str {
    got: str | None = os.environ.get("JAC") or shutil.which("neojac") or shutil.which("jac");
    if not got {
        raise RuntimeError("e2e: neojac not on PATH (set JAC)");
    }
    return got;
}

impl tui_bin -> str {
    pre: str = os.environ.get("JACKAL_TUI_BIN", "");
    if pre {
        return os.path.abspath(pre);
    }
    project_dir: str = app_dir();
    out_dir: str = os.path.join(project_dir, ".jac", "bin");
    os.makedirs(out_dir, exist_ok=True);
    out: str = os.path.join(out_dir, "jackal");
    subprocess.run(
        [jac_bin(), "build", "jackal", "-o", out, "--release"],
        cwd=project_dir,
        check=True,
        timeout=1800,
    );
    os.environ["JACKAL_TUI_BIN"] = out;
    return out;
}

impl Sandbox.write(rel: str, text: str) {
    path: str = os.path.join(self.project, rel);
    os.makedirs(os.path.dirname(path) or self.project, exist_ok=True);
    fh: any = open(path, "w", encoding="utf-8");
    fh.write(text);
    fh.close();
}

impl Sandbox.read(rel: str) -> str {
    fh: any = open(os.path.join(self.project, rel), "r", encoding="utf-8");
    txt: str = fh.read();
    fh.close();
    return txt;
}

impl Sandbox.script(steps: list[dict[str, any]]) {
    fh: any = open(self.script_path, "w", encoding="utf-8");
    fh.write(json.dumps(steps));
    fh.close();
}

impl Sandbox.calls -> list[dict[str, any]] {
    if not os.path.exists(self.log_path) {
        return [];
    }
    out: list[dict[str, any]] = [];
    fh: any = open(self.log_path, "r", encoding="utf-8");
    for line in fh.read().splitlines() {
        if line.strip() {
            out.append(json.loads(line));
        }
    }
    fh.close();
    return out;
}

impl Sandbox.cleanup {
    shutil.rmtree(self.base_dir, ignore_errors=True);
}

impl make_sandbox(files: dict[str, str] | None = None) -> Sandbox {
    base: str = tempfile.mkdtemp(prefix="jackal-e2e-");
    sb = Sandbox(
        base_dir=base,
        project=os.path.join(base, "project"),
        agent_dir=os.path.join(base, "agent"),
        pi_agent_dir=os.path.join(base, "pi-agent"),
        script_path=os.path.join(base, "script.json"),
        log_path=os.path.join(base, "calls.jsonl"),
    );
    os.makedirs(sb.project);
    os.makedirs(sb.agent_dir);
    os.makedirs(sb.pi_agent_dir);
    cfg_fh: any = open(os.path.join(sb.agent_dir, "config.json"), "w");
    cfg_fh.write("{}");
    cfg_fh.close();
    if files is not None {
        for (rel, text) in files.items() {
            sb.write(rel, text);
        }
    }
    return sb;
}

impl TuiSession._read_loop {
    dec: any = codecs.getincrementaldecoder("utf-8")("replace");
    while self.alive {
        try {
            chunk: bytes = b"";
            with released() {
                chunk = os.read(self.master_fd, 65536);
            }
        } except OSError {
            break;
        }
        if not chunk {
            break;
        }
        text: str = dec.decode(chunk);
        self.lock.acquire();
        try {
            self.raw.append(text);
            if self.screen is not None {
                self.screen.write(text);
            }
        } finally {
            self.lock.release();
        }
    }
    self.alive = False;
}

impl TuiSession.send(data: str) {
    os.write(self.master_fd, data.encode("utf-8"));
}

impl TuiSession.type_text(text: str, delay_s: float = 0.005) {
    for ch in text {
        self.send(ch);
        pause(delay_s);
    }
}

impl TuiSession.press(key: str) {
    self.send(KEYS.get(key, key));
}

impl TuiSession.screen_text -> str {
    self.lock.acquire();
    try {
        return self.screen.viewport_text() if self.screen is not None else "";
    } finally {
        self.lock.release();
    }
}

impl TuiSession.raw_output -> str {
    self.lock.acquire();
    try {
        return "".join(self.raw);
    } finally {
        self.lock.release();
    }
}

impl TuiSession.wait_for(needle: str, timeout_s: float = 60.0) -> str {
    deadline: float = time.time() + timeout_s;
    while time.time() < deadline {
        txt: str = self.screen_text();
        if needle in txt {
            return txt;
        }
        if not self.alive and self.proc.poll() is not None {
            break;
        }
        pause(0.05);
    }
    raise AssertionError(
        "timed out waiting for "
            + repr(needle)
            + "\n--- screen ---\n"
            + self.screen_text()
            + "\n--- exit: "
            + str(self.proc.poll()),
    );
}

impl TuiSession.wait_gone(needle: str, timeout_s: float = 30.0) -> str {
    deadline: float = time.time() + timeout_s;
    while time.time() < deadline {
        txt: str = self.screen_text();
        if needle not in txt {
            return txt;
        }
        if not self.alive and self.proc.poll() is not None {
            break;
        }
        pause(0.05);
    }
    raise AssertionError(
        "timed out waiting for "
            + repr(needle)
            + " to disappear\n--- screen ---\n"
            + self.screen_text()
            + "\n--- exit: "
            + str(self.proc.poll()),
    );
}

impl TuiSession.wait_exit(timeout_s: float = 30.0) -> int | None {
    try {
        with released() {
            return int(self.proc.wait(timeout=timeout_s));
        }
    } except subprocess.TimeoutExpired {
        return None;
    }
}

impl TuiSession.close {
    if self.proc is not None and self.proc.poll() is None {
        try {
            os.killpg(int(self.proc.pid), 15);
        } except Exception {}
        try {
            with released() {
                self.proc.wait(timeout=10);
            }
        } except Exception {
            try {
                os.killpg(int(self.proc.pid), 9);
            } except Exception {}
        }
    }
    self.alive = False;
    try {
        os.close(self.master_fd);
    } except OSError {}
}

impl spawn_tui(
    sb: Sandbox,
    cols: int = 100,
    rows: int = 30,
    env_extra: dict[str, str] | None = None,
    boot_timeout_s: float = 240.0,
) -> TuiSession {
    binary: str = tui_bin();
    (master_fd, slave_fd) = pty.openpty();
    fcntl.ioctl(slave_fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0));
    env: dict[str, str] = dict(os.environ);
    for k in [
        "OPENROUTER_API_KEY",
        "OPENAI_API_KEY",
        "DEEPSEEK_API_KEY",
        "ZAI_API_KEY",
        "JACKAL_MODE",
        "JAC_HANDOFF",
    ] {
        env.pop(k, None);
    }
    env["JACKAL_MODEL"] = "mock";
    env["JACKAL_MOCK_SCRIPT"] = sb.script_path;
    env["JACKAL_MOCK_LOG"] = sb.log_path;
    env["JACKAL_AGENT_DIR"] = sb.agent_dir;
    env["PI_CODING_AGENT_DIR"] = sb.pi_agent_dir;
    env["JACKAL_MCP_NO_IMPORT"] = "1";
    env["TERM"] = "xterm-256color";
    env["COLUMNS"] = str(cols);
    env["LINES"] = str(rows);
    if env_extra is not None {
        for (k, v) in env_extra.items() {
            env[k] = v;
        }
    }
    proc: any = subprocess.Popen(
        [binary],
        stdin=slave_fd,
        stdout=slave_fd,
        stderr=slave_fd,
        cwd=sb.project,
        env=env,
        start_new_session=True,
        close_fds=True,
    );
    os.close(slave_fd);
    sess = TuiSession(
        proc=proc,
        master_fd=master_fd,
        screen=EmulatedTerminal(cols, rows),
        raw=[],
        lock=session_lock(),
        alive=True,
    );
    sess.reader = start_session_thread(sess._read_loop, (), "tui-reader");
    try {
        sess.wait_for("\u203a", boot_timeout_s);
    } except AssertionError {
        sess.close();
        raise;
    }
    return sess;
}

impl fixture_path(name: str) -> str {
    return os.path.join(app_dir(), "e2e", "fixtures", name);
}

impl write_project_config(sb: Sandbox, cfg: dict[str, any]) {
    sb.write(".jackal/config.json", json.dumps(cfg));
}
