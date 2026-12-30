impl account_path -> str {
    return os.path.join(
        os.environ.get("JACKAL_AGENT_DIR", os.path.expanduser("~/.jackal")), "codex-accounts.json"
    );
}

impl read_accounts -> dict[str, any] {
    path = account_path();
    if not os.path.exists(path) {
        return {"accounts": {}, "active": ""};
    }
    with open(path) as source {
        data: any = json.load(source);
    }
    if not isinstance(data, dict) or not isinstance(data.get("accounts"), dict) {
        raise ValueError("Invalid OpenAI account store");
    }
    return data;
}

impl write_accounts(data: dict[str, any]) {
    path = account_path();
    directory = os.path.dirname(path);
    os.makedirs(directory, mode=448, exist_ok=True);
    (fd, temporary) = tempfile.mkstemp(prefix=".openai-", dir=directory);
    try {
        with os.fdopen(fd, "w") as target {
            target.write(json.dumps(data));
            target.flush();
            os.fsync(target.fileno());
        }
        os.replace(temporary, path);
    } finally {
        if os.path.exists(temporary) {
            os.unlink(temporary);
        }
    }
}

impl account_lock -> any {
    directory = os.path.dirname(account_path());
    os.makedirs(directory, mode=448, exist_ok=True);
    fd = os.open(account_path() + ".lock", os.O_CREAT | os.O_RDWR, 384);
    lock = os.fdopen(fd, "a+");
    with released() {
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX);
    }
    return lock;
}

impl request_json(
    url: str, fields: dict[str, str] | None = None, bearer: str = ""
) -> dict[str, any] {
    headers: dict[str, str] = codex_headers(bearer) if bearer else {};
    headers["Accept"] = "application/json";
    body: bytes | None = None;
    if fields is not None {
        headers["Content-Type"] = "application/x-www-form-urlencoded";
        body = urllib.parse.urlencode(fields).encode("ascii");
    }
    req = urllib.request.Request(url, data=body, headers=headers);
    raw: bytes = b"";
    with released() {
        with urllib.request.urlopen(req, timeout=20.0) as response {
            raw = response.read(1048576);
        }
    }
    data: any = json.loads(raw.decode("utf-8"));
    if not isinstance(data, dict) {
        raise ValueError("Invalid OpenAI response");
    }
    return data;
}

impl selected_account -> dict[str, any] {
    data = read_accounts();
    record: any = data["accounts"].get(str(data.get("active", "")), {});
    return record if isinstance(record, dict) else {};
}

impl configured_account -> bool {
    try {
        return bool(selected_account().get("refresh", ""));
    } except Exception {
        return False;
    }
}

impl jwt_claims(token: str) -> dict[str, any] {
    parts = token.split(".");
    if len(parts) != 3 {
        return {};
    }
    try {
        payload = parts[1] + "=" * (-len(parts[1]) % 4);
        data: any = json.loads(base64.urlsafe_b64decode(payload.encode("ascii")));
    } except Exception {
        return {};
    }
    return data if isinstance(data, dict) else {};
}

impl record_key(record: dict[str, any]) -> str {
    return "codex:" + str(record["account_id"]) + ":" + str(record["subject"]);
}

impl token_record(tokens: dict[str, any], previous: dict[str, any] = {}) -> dict[str, any] {
    access: any = tokens.get("access_token");
    refresh: any = tokens.get("refresh_token") or previous.get("refresh", "");
    identity: any = tokens.get("id_token") or previous.get("id_token", "");
    if not isinstance(access, str) or not access or not isinstance(refresh, str) or not refresh {
        raise ValueError("OpenAI did not return renewable credentials");
    }
    claims = jwt_claims(access);
    id_claims = jwt_claims(identity) if isinstance(identity, str) else {};
    auth: any = claims.get(AUTH_CLAIM) or id_claims.get(AUTH_CLAIM) or {};
    profile: any = claims.get(PROFILE_CLAIM) or {};
    if not isinstance(auth, dict) {
        auth = {};
    }
    account = str(auth.get("chatgpt_account_id", "") or previous.get("account_id", ""));
    subject = str(
        id_claims.get("sub", "") or claims.get("sub", "") or previous.get("subject", "")
    );
    if not account or not subject {
        raise ValueError("OpenAI token lacks ChatGPT account identity");
    }
    if previous
        and (previous.get("account_id") != account or previous.get("subject") != subject)
    {
        raise ValueError("Refreshed token belongs to a different ChatGPT account");
    }
    expires: any = tokens.get("expires_in");
    expires_at = 0;
    if isinstance(expires, (int, float)) and not isinstance(expires, bool) and expires > 0 {
        expires_at = int((time.time() + float(expires)) * 1000);
    } elif isinstance(claims.get("exp"), (int, float)) {
        expires_at = int(float(claims["exp"]) * 1000);
    } else {
        raise ValueError("OpenAI returned an invalid token lifetime");
    }
    email = str(
        id_claims.get("email", "")
        or (profile.get("email", "") if isinstance(profile, dict) else "")
        or previous.get("email", "")
    );
    return {
        "type": "oauth",
        "client_id": CODEX_CLIENT_ID,
        "account_id": account,
        "subject": subject,
        "email": email,
        "plan": str(auth.get("chatgpt_plan_type", "") or previous.get("plan", "")),
        "id_token": identity if isinstance(identity, str) else "",
        "access": access,
        "refresh": refresh,
        "expires": expires_at,
    };
}

impl save_account(record: dict[str, any]) {
    with account_lock() {
        data = read_accounts();
        key = record_key(record);
        data["accounts"][key] = record;
        data["active"] = key;
        write_accounts(data);
    }
}

impl access_token(account_key: str = "", rejected: str = "") -> str {
    with account_lock() {
        data = read_accounts();
        key = account_key or str(data.get("active", ""));
        record: dict[str, any] = data["accounts"].get(key, {});
        if not record.get("refresh") {
            raise ValueError("Use /login openai to continue with ChatGPT");
        }
        current = str(record.get("access", ""));
        if current
            and current != rejected
            and int(record.get("expires", 0)) > int(time.time() * 1000) + 60000
        {
            return current;
        }
        tokens = request_json(
            ISSUER + "/oauth/token",
            {
                "grant_type": "refresh_token",
                "refresh_token": str(record["refresh"]),
                "client_id": CODEX_CLIENT_ID,
            },
        );
        updated = token_record(tokens, record);
        data["accounts"][key] = updated;
        write_accounts(data);
        return str(updated["access"]);
    }
}

impl codex_headers(token: str) -> dict[str, str] {
    auth: any = jwt_claims(token).get(AUTH_CLAIM, {});
    if not isinstance(auth, dict) {
        auth = {};
    }
    headers: dict[str, str] = {
        "Authorization": "Bearer " + token,
        "originator": CODEX_ORIGINATOR,
        "version": CODEX_VERSION,
        "User-Agent": "jackal/" + CODEX_VERSION,
    };
    account = str(auth.get("chatgpt_account_id", ""));
    if account {
        headers["ChatGPT-Account-Id"] = account;
    }
    for name in ["chatgpt_data_residency", "chatgpt_compute_residency"] {
        value: any = auth.get(name);
        if isinstance(value, str) and value.strip() {
            if value.strip().lower() != "no_constraint" {
                headers[RESIDENCY_HEADER] = value.strip();
            }
            break;
        }
    }
    return headers;
}

impl logout_account -> str {
    with account_lock() {
        data = read_accounts();
        key = str(data.get("active", ""));
        record: dict[str, any] = data["accounts"].get(key, {});
        refresh = str(record.get("refresh", ""));
        for field in ["access", "refresh", "id_token", "expires"] {
            record.pop(field, None);
        }
        if key {
            data["accounts"][key] = record;
        }
        write_accounts(data);
        if not refresh {
            return "No active ChatGPT session";
        }
        try {
            discovery = request_json(ISSUER + "/.well-known/openid-configuration");
            endpoint = str(discovery.get("revocation_endpoint", ""));
            if not endpoint.startswith(ISSUER + "/") {
                raise ValueError("Invalid revocation endpoint");
            }
            fields: dict[str, str] = {
                "token": refresh,
                "token_type_hint": "refresh_token",
                "client_id": CODEX_CLIENT_ID,
            };
            req = urllib.request.Request(
                endpoint,
                data=urllib.parse.urlencode(fields).encode("ascii"),
                headers={"Content-Type": "application/x-www-form-urlencoded"},
            );
            with released() {
                with urllib.request.urlopen(req, timeout=20.0) as response {
                    response.read(4096);
                }
            }
            return "Signed out of ChatGPT";
        } except Exception {
            return "Signed out locally; remote session revocation could not be confirmed";
        }
    }
}

impl select_account(key: str) -> bool {
    with account_lock() {
        data = read_accounts();
        record: any = data["accounts"].get(key);
        if not isinstance(record, dict) {
            raise ValueError("Unknown ChatGPT account");
        }
        data["active"] = key;
        write_accounts(data);
        return bool(record.get("refresh", ""));
    }
}

impl account_revision -> str {
    try {
        data = read_accounts();
        key = str(data.get("active", ""));
        record: any = data["accounts"].get(key, {});
        return key if isinstance(record, dict) and record.get("refresh") else "";
    } except Exception {
        return "";
    }
}
