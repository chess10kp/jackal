impl CallbackHandler.log_message(format: str, *args: any) {}

impl CallbackHandler.setup {
    self.request.settimeout(2.0);
    http.server.BaseHTTPRequestHandler.setup(self);
}

impl CallbackHandler.do_GET {
    with held() {
        self._answer_callback();
    }
}

impl callback_fields(attempt: LoginAttempt, address: str) -> dict[str, str] {
    text = address.strip();
    if not text or len(text) > 4096 {
        return {};
    }
    parsed = urllib.parse.urlparse(text);
    if parsed.scheme or parsed.netloc {
        if parsed.scheme != "http" or parsed.hostname not in ["localhost", "127.0.0.1"] {
            return {};
        }
    }
    if parsed.path != ("/callback" if attempt.claude else "/auth/callback") {
        return {};
    }
    values: dict[str, list[str]] = urllib.parse.parse_qs(
        parsed.query, keep_blank_values=True, max_num_fields=16
    );
    result: dict[str, str] = {};
    for key in ["state", "code", "error"] {
        items: any = values.get(key, []);
        if len(items) > 1 {
            return {};
        }
        result[key] = str(items[0]) if len(items) == 1 else "";
    }
    if not attempt.state or not secrets.compare_digest(result["state"], attempt.state) {
        return {};
    }
    if not result["code"] and not result["error"] {
        return {};
    }
    return result;
}

impl CallbackHandler._answer_callback {
    attempt: LoginAttempt = (self.server as LoginServer).attempt;
    result = callback_fields(attempt, self.path);
    if not result {
        self.send_response(400);
        self.end_headers();
        self.wfile.write(b"Invalid sign-in callback. Return to Jackal.");
        return;
    }
    if not attempt.callback {
        attempt.callback = result;
    }
    self.send_response(200);
    self.send_header("Content-Type", "text/plain; charset=utf-8");
    self.send_header("Cache-Control", "no-store");
    self.send_header("Referrer-Policy", "no-referrer");
    self.end_headers();
    self.wfile.write(b"Sign-in response received. Return to Jackal to check the result.");
}

impl finish_callback(attempt: LoginAttempt) -> dict[str, any] {
    result = attempt.callback;
    if not attempt.state
        or not secrets.compare_digest(str(result.get("state", "")), attempt.state) {
        raise ValueError("Sign-in state did not match");
    }
    if result.get("error") {
        raise ValueError("ChatGPT authorization was declined or failed");
    }
    if not result.get("code") {
        raise ValueError("ChatGPT returned no authorization code; start sign-in again");
    }
    tokens = request_json(
        ISSUER + "/oauth/token",
        {
            "grant_type": "authorization_code",
            "client_id": CODEX_CLIENT_ID,
            "code": str(result["code"]),
            "code_verifier": attempt.verifier,
            "redirect_uri": attempt.redirect_uri,
        },
    );
    return token_record(tokens, attempt.previous);
}

impl run_login(attempt: LoginAttempt) {
    try {
        attempt.previous = {} if attempt.new_account else selected_account();
        attempt.state = secrets.token_urlsafe(32);
        attempt.verifier = secrets.token_urlsafe(64);
        port = CALLBACK_PORTS[0];
        for candidate in CALLBACK_PORTS {
            try {
                server = LoginServer(("127.0.0.1", candidate), CallbackHandler);
            } except OSError {
                continue;
            }
            server.timeout = 0.25;
            server.attempt = attempt;
            attempt.server = server;
            port = candidate;
            break;
        }
        attempt.redirect_uri = "http://localhost:" + str(port) + "/auth/callback";
        fields: dict[str, str] = {
            "response_type": "code",
            "client_id": CODEX_CLIENT_ID,
            "redirect_uri": attempt.redirect_uri,
            "scope": "openid profile email offline_access api.connectors.read api.connectors.invoke",
            "code_challenge": base64.urlsafe_b64encode(
                hashlib.sha256(attempt.verifier.encode("ascii")).digest()
            ).decode("ascii").rstrip("="),
            "code_challenge_method": "S256",
            "state": attempt.state,
            "id_token_add_organizations": "true",
            "codex_cli_simplified_flow": "true",
            "originator": CODEX_ORIGINATOR,
        };
        url = ISSUER + "/oauth/authorize?" + urllib.parse.urlencode(fields);
        LOGIN_EVENTS.put({
            "kind": "browser",
            "attempt": attempt,
            "url": url,
            "listening": attempt.server is not None,
        });
        try {
            with released() {
                webbrowser.open(url);
            }
        } except Exception {
        }
        deadline = time.monotonic() + 300.0;
        while not attempt.cancelled and not attempt.callback and time.monotonic() < deadline {
            listener: any = attempt.server;
            if listener is None {
                pause(0.25);
            } else {
                with released() {
                    listener.handle_request();
                }
            }
        }
        if attempt.cancelled {
            return;
        }
        if not attempt.callback {
            raise ValueError("ChatGPT sign-in timed out; try /login openai again");
        }
        record = finish_callback(attempt);
        with _login_guard {
            if attempt.cancelled {
                return;
            }
            save_account(record);
        }
        LOGIN_EVENTS.put({"kind": "success", "attempt": attempt});
    } except Exception {
        if not attempt.cancelled {
            LOGIN_EVENTS.put({
                "kind": "error",
                "attempt": attempt,
                "message": "ChatGPT sign-in failed. Check authorization and network access, then try /login openai again.",
            });
        }
    } finally {
        if attempt.server is not None {
            attempt.server.server_close();
        }
        attempt.verifier = "";
    }
}

impl cancel_login {
    with _login_guard {
        for attempt in _attempts {
            attempt.cancelled = True;
            if attempt.claude {
                attempt.claude["cancelled"] = "1";
            }
        }
        _attempts.clear();
    }
}

impl start_login(new_account: bool = False) {
    cancel_login();
    attempt = LoginAttempt(new_account=new_account);
    _attempts.append(attempt);
    start_session_thread(run_login, (attempt, ), "jackal-login");
}

impl start_claude_login {
    cancel_login();
    attempt = LoginAttempt(claude=anthropic_begin());
    attempt.state = attempt.claude["state"];
    _attempts.append(attempt);
    start_session_thread(run_claude_login, (attempt, ), "jackal-claude-login");
}

impl submit_login_callback(value: str) {
    for attempt in list(_attempts) {
        if attempt.cancelled {
            continue;
        }
        if attempt.claude {
            if not attempt.pasted and not attempt.callback {
                attempt.pasted = value;
                LOGIN_EVENTS.put({"kind": "callback_received", "attempt": attempt});
            }
            return;
        }
        if attempt.verifier {
            if attempt.callback {
                return;
            }
            result = callback_fields(attempt, value);
            if result {
                attempt.callback = result;
                LOGIN_EVENTS.put({"kind": "callback_received", "attempt": attempt});
            } else {
                LOGIN_EVENTS.put({
                    "kind": "callback_rejected",
                    "attempt": attempt,
                    "message": "That address does not match this sign-in. Paste the full http://localhost:…/auth/callback address from the browser bar.",
                });
            }
            return;
        }
    }
}

impl run_claude_login(attempt: LoginAttempt) {
    try {
        if attempt.cancelled {
            return;
        }
        try {
            port = int(urllib.parse.urlparse(attempt.claude["redirect_uri"]).port);
            server = LoginServer(("127.0.0.1", port), CallbackHandler);
            server.attempt = attempt;
            server.timeout = 0.25;
            attempt.server = server;
        } except OSError {
            attempt.server = None;
        }
        url = attempt.claude["url"];
        LOGIN_EVENTS.put({"kind": "claude_browser", "attempt": attempt, "url": url});
        try {
            with released() {
                webbrowser.open(url);
            }
        } except Exception {
        }
        deadline = time.monotonic() + 300.0;
        while not attempt.cancelled and not attempt.callback and not attempt.pasted
            and time.monotonic() < deadline {
            listener: any = attempt.server;
            if listener is None {
                pause(0.25);
            } else {
                with released() {
                    listener.handle_request();
                }
            }
        }
        if attempt.cancelled {
            return;
        }
        if attempt.callback.get("error") {
            message = "Claude authorization was declined.";
        } elif attempt.callback.get("code") {
            message = anthropic_finish(
                attempt.claude, attempt.callback["code"] + "#" + attempt.callback["state"]
            );
        } elif attempt.pasted {
            message = anthropic_finish(attempt.claude, attempt.pasted);
        } else {
            message = "Claude sign-in timed out or returned no code. Try /login anthropic again.";
        }
        LOGIN_EVENTS.put({
            "kind": "error" if message else "claude_success",
            "attempt": attempt,
            "message": message,
        });
    } except Exception {
        LOGIN_EVENTS.put({
            "kind": "error", "attempt": attempt,
            "message": "Claude sign-in failed. Try /login anthropic again.",
        });
    } finally {
        if attempt.server is not None {
            attempt.server.server_close();
        }
        attempt.pasted = "";
        attempt.claude.clear();
    }
}

impl poll_login -> dict[str, any] {
    while True {
        try {
            event: any = LOGIN_EVENTS.get_nowait();
        } except queue.Empty {
            return {};
        }
        if not event["attempt"].cancelled {
            return event;
        }
    }
}

impl run_logout(attempt: LoginAttempt) {
    try {
        message = logout_account();
        LOGIN_EVENTS.put({"kind": "logout", "attempt": attempt, "message": message});
    } except Exception {
        LOGIN_EVENTS.put({
            "kind": "error",
            "attempt": attempt,
            "message": "Could not sign out of ChatGPT; check the account store is writable",
        });
    }
}

impl start_logout {
    cancel_login();
    attempt = LoginAttempt();
    _attempts.append(attempt);
    start_session_thread(run_logout, (attempt, ), "jackal-login");
}
