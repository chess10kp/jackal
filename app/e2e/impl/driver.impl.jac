impl Driver.environment -> dict[str, str] {
    return {
        "HOME": self.sb.base_dir,
        "PATH": os.environ.get("PATH", "/bin:/usr/bin"),
        "LANG": "C.UTF-8",
        "TERM": "xterm-256color",
        "JACKAL_AGENT_DIR": self.sb.agent_dir,
        "PI_CODING_AGENT_DIR": self.sb.pi_agent_dir,
        "JACKAL_MODEL": "mock",
        "JACKAL_MOCK_SCRIPT": self.sb.script_path,
        "JACKAL_MOCK_LOG": self.sb.log_path,
        "JACKAL_TRUST_PROJECT": "0",
        "JACKAL_MCP_NO_IMPORT": "1",
        "JACKAL_SKIP_NET_TESTS": "1",
        "JACKAL_SANDBOX_ROOT": self.sb.project,
    };
}

impl Driver.text -> str {
    return self.term.viewport_text();
}

impl Driver.start(steps: list[dict[str, any]], cols: int = 140, rows: int = 40) {
    self.sb.script(steps);
    self.term = EmulatedTerminal(cols, rows);
    self.decoder = codecs.getincrementaldecoder("utf-8")("replace");
    (master, slave) = pty.openpty();
    self.fd = master;
    started = time.monotonic();
    try {
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0));
        self.proc = subprocess.Popen(
            [self.binary], stdin=slave, stdout=slave, stderr=slave,
            cwd=self.sb.project, env=self.environment(), start_new_session=True, close_fds=True
        );
    } finally {
        os.close(slave);
    }
    def ready(view: str) -> bool {
        return "jackal" in view and "mock" in view;
    }
    self._frame("startup", ready, started);
}

impl Driver._read(deadline: float, label: str) -> bytes {
    remaining = deadline - time.monotonic();
    fd = self.fd;
    chunk: bytes = b"";
    if remaining > 0.0 {
        with released() {
            readable = select.select([fd], [], [], remaining);
            if readable[0] {
                try {
                    chunk = os.read(fd, 65536);
                } except OSError as err {
                    if err.errno != errno.EIO {
                        raise;
                    }
                }
                return chunk;
            }
        }
    }
    raise TimeoutError(label + ": deadline exceeded");
}

impl Driver._frame(label: str, matches: Callable, started: float) {
    while True {
        end = self.pending.find(FRAME_END);
        if end < 0 {
            chunk = self._read(started + 8.0, label);
            self.received = time.monotonic();
            if not chunk {
                raise RuntimeError(label + ": PTY closed, exit=" + str(self.proc.poll()));
            }
            self.pending += str(self.decoder.decode(chunk));
            if len(self.pending) > 4194304 {
                raise RuntimeError(label + ": unterminated terminal update");
            }
            continue;
        }
        stop = end + len(FRAME_END);
        self.term.write(self.pending[:stop]);
        self.pending = self.pending[stop:];
        if self.received >= started and matches(self.text()) {
            if label not in self.samples {
                self.samples[label] = [];
            }
            self.samples[label].append((self.received - started) * 1000.0);
            return;
        }
    }
}

impl Driver.send(keys: str, label: str, matches: Callable) {
    data = keys.encode("utf-8");
    started = time.monotonic();
    if os.write(self.fd, data) != len(data) {
        raise RuntimeError(label + ": partial input write");
    }
    self._frame(label, matches, started);
}

impl Driver.resize(cols: int, rows: int, matches: Callable) {
    self.term.resize(cols, rows);
    started = time.monotonic();
    fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0));
    self._frame("resize", matches, started);
}

impl Driver.close_cleanly {
    deadline = time.monotonic() + 4.0;
    os.write(self.fd, b"\x04");
    tail = self.pending;
    while True {
        chunk = self._read(deadline, "shutdown");
        if not chunk {
            break;
        }
        tail = (tail + str(self.decoder.decode(chunk)))[-65536:];
    }
    proc = self.proc;
    code: int = -1;
    with released() {
        code = int(proc.wait(timeout=2.0));
    }
    if code != 0 {
        raise RuntimeError("nonzero exit on Ctrl+D: " + str(code));
    }
    if "\x1b[?1049l" not in tail or "\x1b[?25h" not in tail {
        raise RuntimeError("terminal modes not restored");
    }
}

impl Driver.cleanup {
    try {
        proc = self.proc;
        if proc is not None and proc.poll() is None {
            try {
                os.killpg(int(proc.pid), 9);
            } except ProcessLookupError {}
            with released() {
                proc.wait(timeout=2.0);
            }
        }
    } finally {
        if self.fd >= 0 {
            os.close(self.fd);
        }
        self.sb.cleanup();
    }
}
