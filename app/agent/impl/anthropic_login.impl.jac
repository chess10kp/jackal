impl anthropic_redirect_uri -> str {
    port = os.environ.get("JACKAL_ANTHROPIC_OAUTH_CALLBACK_PORT", "").strip();
    if not port.isdigit() or not (0 < int(port) < 65536) {
        port = str(ANTHROPIC_CALLBACK_PORT);
    }
    return "http://localhost:" + port + ANTHROPIC_CALLBACK_PATH;
}

impl anthropic_begin -> dict[str, str] {
    verifier = secrets.token_urlsafe(64);
    state = secrets.token_urlsafe(32);
    redirect = anthropic_redirect_uri();
    challenge = base64.urlsafe_b64encode(
        hashlib.sha256(verifier.encode("ascii")).digest()
    ).decode("ascii").rstrip("=");
    fields: dict[str, str] = {
        "code": "true",
        "client_id": ANTHROPIC_CLIENT_ID,
        "response_type": "code",
        "redirect_uri": redirect,
        "scope": " ".join(ANTHROPIC_LOGIN_SCOPES),
        "code_challenge": challenge,
        "code_challenge_method": "S256",
        "state": state,
    };
    return {
        "url": ANTHROPIC_AUTHORIZE_URL + "?" + urllib.parse.urlencode(fields),
        "state": state,
        "verifier": verifier,
        "redirect_uri": redirect,
    };
}

impl anthropic_parse_pasted(pasted: str, expected_state: str) -> tuple[str, str] {
    text = pasted.strip();
    if not text {
        return ("", "");
    }
    if "://" in text {
        parsed = urllib.parse.urlparse(text);
        values: dict[str, list[str]] = urllib.parse.parse_qs(
            parsed.query or parsed.fragment, keep_blank_values=True, max_num_fields=16
        );
        codes = values.get("code", []);
        states = values.get("state", []);
        if len(codes) != 1 or len(states) > 1 {
            return ("", "");
        }
        return (str(codes[0]), str(states[0]) if states else expected_state);
    }
    if "#" in text {
        (code, _, state) = text.partition("#");
        return (code.strip(), state.strip());
    }
    return (text, expected_state);
}

impl anthropic_finish(attempt: dict[str, str], pasted: str) -> str {
    expected = str(attempt.get("state", ""));
    verifier = str(attempt.get("verifier", ""));
    if not expected or not verifier {
        return "Anthropic sign-in was not started; run /login anthropic again";
    }
    (code, state) = anthropic_parse_pasted(pasted, expected);
    if not code {
        return "Paste the redirect URL or authorization code from the browser";
    }
    if not secrets.compare_digest(state, expected) {
        return "Anthropic sign-in state did not match; run /login anthropic again";
    }
    try {
        tokens = _anthropic_post(
            ANTHROPIC_TOKEN_URL,
            {
                "grant_type": "authorization_code",
                "client_id": ANTHROPIC_CLIENT_ID,
                "code": code,
                "state": state,
                "redirect_uri": str(attempt.get("redirect_uri", "")) or anthropic_redirect_uri(),
                "code_verifier": verifier,
            },
        );
        record = _anthropic_record(tokens, {}, True);
    } except Exception {
        return "Anthropic sign-in failed. Check the code and network access, then try /login anthropic again.";
    }
    with _anthropic_guard {
        if attempt.get("cancelled") {
            return "Anthropic sign-in was cancelled";
        }
        path = resolve_auth_path();
        if not save_auth_file(
            path, credential_set(load_auth_file(path), ANTHROPIC_PROVIDER, record)
        ) {
            return "Could not save Anthropic credentials; check the auth file is writable";
        }
    }
    return "";
}

impl anthropic_headers -> dict[str, str] {
    headers: dict[str, str] = {"anthropic-version": ANTHROPIC_API_VERSION};
    with _anthropic_guard {
        path = resolve_auth_path();
        cred = credential_get(load_auth_file(path), ANTHROPIC_PROVIDER);
        if cred is not None and cred["type"] == "oauth" {
            if now_ms() >= cred["expires"] - ANTHROPIC_REFRESH_WINDOW_MS {
                refreshed = _anthropic_refresh(cred);
                current = credential_get(load_auth_file(path), ANTHROPIC_PROVIDER);
                if current is None or current.get("refresh") != cred["refresh"] {
                    raise ValueError("Anthropic sign-in changed during refresh; run /login anthropic");
                }
                if not save_auth_file(
                    path, credential_set(load_auth_file(path), ANTHROPIC_PROVIDER, refreshed)
                ) {
                    raise ValueError("Could not save refreshed Anthropic credentials");
                }
                cred = refreshed;
            }
            headers["authorization"] = "Bearer " + str(cred["access"]);
            headers["anthropic-beta"] = ANTHROPIC_OAUTH_BETAS;
            return headers;
        }
    }
    key = str(cred["key"]) if cred is not None else os.environ.get("ANTHROPIC_API_KEY", "").strip();
    if not key {
        raise ValueError("Anthropic is not configured; run /login anthropic or set ANTHROPIC_API_KEY");
    }
    headers["x-api-key"] = key;
    return headers;
}

impl _anthropic_post(
    url: str, body: dict[str, any]
) -> dict[str, any] {
    sent: dict[str, str] = {
        "Accept": "application/json, text/plain, */*",
        "Content-Type": "application/json",
    };
    req = urllib.request.Request(
        url, data=json.dumps(body).encode("utf-8"), headers=sent, method="POST"
    );
    raw: bytes = b"";
    with released() {
        with urllib.request.urlopen(req, timeout=30.0) as response {
            raw = response.read(1048576);
        }
    }
    data: any = json.loads(raw.decode("utf-8"));
    if not isinstance(data, dict) {
        raise ValueError("Invalid Anthropic token response");
    }
    return data;
}

impl _anthropic_record(
    tokens: dict[str, any], previous: dict[str, any], login: bool
) -> dict[str, any] {
    access = tokens.get("access_token");
    refresh = tokens.get("refresh_token");
    expires_in = tokens.get("expires_in");
    if not isinstance(access, str) or not access {
        raise ValueError("Anthropic token response had no access token");
    }
    if not isinstance(refresh, str) or not refresh {
        raise ValueError("Anthropic token response had no refresh token");
    }
    if not isinstance(expires_in, (int, float)) or isinstance(expires_in, bool) {
        raise ValueError("Anthropic token response had no expiry");
    }
    now = now_ms();
    record: dict[str, any] = dict(previous);
    record.update({
        "type": "oauth",
        "access": access,
        "refresh": refresh,
        "expires": now + int(expires_in * 1000),
    });
    grant_end = tokens.get("refresh_token_expires_in");
    if isinstance(grant_end, (int, float)) and not isinstance(grant_end, bool) {
        record["refreshExpires"] = now + int(grant_end * 1000);
    }
    if isinstance(tokens.get("scope"), str) and tokens["scope"] {
        record["scope"] = tokens["scope"];
    }
    account: any = tokens.get("account");
    if isinstance(account, dict) {
        if isinstance(account.get("uuid"), str) and account["uuid"] {
            record["accountId"] = account["uuid"];
        }
        if isinstance(account.get("email_address"), str) and account["email_address"] {
            record["email"] = account["email_address"];
        }
    }
    org: any = tokens.get("organization");
    if login and isinstance(org, dict) {
        if isinstance(org.get("uuid"), str) and org["uuid"] {
            record["orgId"] = org["uuid"];
        }
        if isinstance(org.get("name"), str) and org["name"] {
            record["orgName"] = org["name"];
        }
    }
    return record;
}

impl _anthropic_refresh_scope(stored: str) -> str {
    granted = stored.split();
    if granted and not all([scope in granted for scope in ANTHROPIC_REFRESH_SCOPES]) {
        return stored.strip();
    }
    return " ".join(ANTHROPIC_REFRESH_SCOPES);
}

impl _anthropic_refresh(cred: dict[str, any]) -> dict[str, any] {
    try {
        tokens = _anthropic_post(
            ANTHROPIC_REFRESH_URL,
            {
                "grant_type": "refresh_token",
                "refresh_token": str(cred["refresh"]),
                "client_id": ANTHROPIC_CLIENT_ID,
                "scope": _anthropic_refresh_scope(str(cred.get("scope", ""))),
            },
        );
    } except urllib.error.HTTPError as err {
        detail = "";
        try {
            with released() {
                detail = err.read(65536).decode("utf-8", "replace");
            }
        } except Exception {
            detail = "";
        }
        if "invalid_grant" in detail and "account_on_hold" not in detail {
            raise ValueError("Anthropic sign-in expired; run /login anthropic");
        }
        raise ValueError("Anthropic token refresh failed (HTTP " + str(err.code) + ")");
    } except (OSError, ValueError) {
        raise ValueError("Anthropic token refresh failed; check network access");
    }
    return _anthropic_record(tokens, cred, False);
}
