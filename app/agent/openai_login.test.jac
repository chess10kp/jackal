import os;
import json;
import stat;
import tempfile;
import base64;
import from .sync { released, start_session_thread, join_thread }
import urllib.request;
import urllib.error;
import from .openai_login {
    LoginAttempt,
    LoginServer,
    CallbackHandler,
    finish_callback,
    callback_fields,
}
import from .openai_accounts {
    read_accounts,
    write_accounts,
    save_account,
    selected_account,
    account_path,
    token_record,
    access_token,
    codex_headers,
    AUTH_CLAIM,
}

test "callback state and code are checked before token exchange" {
    for callback in [
        {"state": "wrong", "code": "secret"},
        {"state": "pending", "error": "access_denied", "code": "secret"},
        {"state": "pending", "code": ""},
        {"code": "secret"},
    ] {
        attempt = LoginAttempt(state="pending", callback=callback);
        rejected = False;
        try {
            finish_callback(attempt);
        } except ValueError {
            rejected = True;
        }
        assert rejected, "invalid callback must not exchange credentials";
    }
}

test "pasted callback address must match the pending sign-in" {
    attempt = LoginAttempt(state="pending");
    for address in [
        "http://localhost:1455/auth/callback?state=foreign&code=secret",
        "https://localhost:1455/auth/callback?state=pending&code=secret",
        "http://evil.example/auth/callback?state=pending&code=secret",
        "http://localhost:1455/wrong?state=pending&code=secret",
        "http://localhost:1455/auth/callback?state=pending&state=pending&code=secret",
        "http://localhost:1455/auth/callback?state=pending",
        "secret",
    ] {
        assert not callback_fields(attempt, address), "rejected: " + address;
    }
    accepted = callback_fields(
        attempt, "  http://localhost:1457/auth/callback?code=secret&state=pending\n"
    );
    assert accepted["code"] == "secret" and not accepted["error"], "browser-bar address accepted";
    assert not callback_fields(LoginAttempt(), "/auth/callback?state=&code=x"), "no empty state";
}

def fake_jwt(claims: dict[str, any]) -> str {
    def part(value: dict[str, any]) -> str {
        return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip("=");
    }
    return part({"alg": "none"}) + "." + part(claims) + ".sig";
}

def codex_access(account: str, subject: str = "subject") -> str {
    return fake_jwt(
        {
            "sub": subject,
            "exp": 4102444800,
            AUTH_CLAIM: {"chatgpt_account_id": account, "chatgpt_compute_residency": "us"},
        }
    );
}

test "codex account store isolates workspaces and creates private atomic files" {
    old = os.environ.get("JACKAL_AGENT_DIR");
    with tempfile.TemporaryDirectory() as directory {
        os.environ["JACKAL_AGENT_DIR"] = directory;
        try {
            first = token_record(
                {"access_token": codex_access("ws-one"), "refresh_token": "first-refresh"}
            );
            second = token_record(
                {"access_token": codex_access("ws-two"), "refresh_token": "second-refresh"}
            );
            save_account(first);
            save_account(second);
            data = read_accounts();
            assert len(data["accounts"]) == 2, "same subject workspaces remain separate";
            assert os.path.basename(account_path()) == "codex-accounts.json", "isolated store";
            assert access_token("codex:ws-one:subject")
                == first["access"], "an existing turn retains its captured account";
            assert access_token() == second["access"], "new turns use the selected account";
            assert selected_account()["refresh"] == "second-refresh", "new account becomes active";
            assert stat.S_IMODE(os.stat(account_path()).st_mode)
                == 384, "credentials are owner-only";
            data["accounts"]["codex:ws-two:subject"]["refresh"] = "rotated";
            write_accounts(data);
            assert selected_account()["refresh"] == "rotated", "replacement is durable";
            assert not [
                name
                for name in os.listdir(directory)
                if name.startswith(".openai-")
            ], "no temporary credential files remain";
        } finally {
            if old is None {
                os.environ.pop("JACKAL_AGENT_DIR", None);
            } else {
                os.environ["JACKAL_AGENT_DIR"] = old;
            }
        }
    }
}

test "tokens without a ChatGPT workspace are rejected and headers carry identity" {
    rejected = False;
    try {
        token_record({"access_token": fake_jwt({"sub": "s", "exp": 4102444800}), "refresh_token": "r"});
    } except ValueError {
        rejected = True;
    }
    assert rejected, "Codex requests need a ChatGPT account id";
    headers = codex_headers(codex_access("ws-one"));
    assert headers["ChatGPT-Account-Id"] == "ws-one", "workspace header";
    assert headers["Authorization"].startswith("Bearer "), "bearer header";
    assert headers["x-openai-internal-codex-residency"] == "us", "residency header";
    assert headers["originator"], "originator header";
}

test "loopback listener rejects foreign state duplicate fields and wrong paths" {
    attempt = LoginAttempt(state="pending");
    server = LoginServer(("127.0.0.1", 0), CallbackHandler);
    server.attempt = attempt;
    def serve {
        with released() {
            server.serve_forever(0.01);
        }
    }
    thread = start_session_thread(serve);
    base = "http://127.0.0.1:" + str(server.server_address[1]);
    try {
        for path in [
            "/auth/callback?state=foreign&code=secret",
            "/wrong?state=pending&code=secret",
            "/auth/callback?state=pending&state=&code=secret",
        ] {
            rejected = False;
            try {
                with released() {
                    urllib.request.urlopen(base + path, timeout=3.0).read();
                }
            } except urllib.error.HTTPError as error {
                rejected = error.code == 400;
            }
            assert rejected
                and not attempt.callback, "invalid request cannot consume the pending login";
        }
        status = 0;
        with released() {
            status = int(urllib.request.urlopen(
                base + "/auth/callback?state=pending&error=access_denied", timeout=3.0
            ).status);
        }
        assert status == 200, "state-validated denial is delivered to the worker";
        assert attempt.callback["error"] == "access_denied", "denial remains distinct from a code";
    } finally {
        server.shutdown();
        server.server_close();
        join_thread(thread, 3.0);
    }
}

test "refresh rotates credentials together and keeps account identity" {
    previous = token_record(
        {"access_token": codex_access("ws-one"), "refresh_token": "old-refresh", "id_token": fake_jwt({"sub": "subject", "email": "test@example.invalid"})}
    );
    record = token_record(
        {"access_token": codex_access("ws-one"), "refresh_token": "new-refresh", "expires_in": 3600},
        previous,
    );
    assert record["refresh"] == "new-refresh", "rotated pair is one record";
    assert record["email"] == "test@example.invalid"
        and record["id_token"] == previous["id_token"], "omitted ID token keeps identity";
    kept = token_record({"access_token": codex_access("ws-one")}, previous);
    assert kept["refresh"] == "old-refresh", "omitted refresh token keeps the old one";
    rejected = False;
    try {
        token_record({"access_token": codex_access("ws-two")}, previous);
    } except ValueError {
        rejected = True;
    }
    assert rejected, "refresh cannot switch workspace under a stored key";
}

test "rejected access token forces a refresh" {
    old = os.environ.get("JACKAL_AGENT_DIR");
    with tempfile.TemporaryDirectory() as directory {
        os.environ["JACKAL_AGENT_DIR"] = directory;
        try {
            record = token_record({"access_token": codex_access("ws-one"), "refresh_token": "r"});
            save_account(record);
            data = read_accounts();
            data["accounts"]["codex:ws-one:subject"]["access"] = "newer";
            write_accounts(data);
            assert access_token("", record["access"])
                == "newer", "a concurrent refresh is reused rather than refreshed again";
        } finally {
            if old is None {
                os.environ.pop("JACKAL_AGENT_DIR", None);
            } else {
                os.environ["JACKAL_AGENT_DIR"] = old;
            }
        }
    }
}
