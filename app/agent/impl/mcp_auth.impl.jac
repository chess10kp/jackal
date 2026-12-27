import base64;
import hashlib;
import json;
import os;
import re;
import secrets;
import socket;
import threading;
import time;
import urllib.error;
import urllib.parse;
import urllib.request;
import webbrowser;

impl mcp_auth_path -> str {
    agent_dir: str = os.environ.get("JACKAL_AGENT_DIR", "");
    if agent_dir {
        return os.path.join(agent_dir, MCP_AUTH_FILE);
    }
    return os.path.join(os.path.expanduser("~"), ".jackal", MCP_AUTH_FILE);
}

impl mcp_auth_key(name: str, url: str) -> str {
    return str(name) + "|" + str(url);
}

impl mcp_auth_load -> dict[str, any] {
    path: str = mcp_auth_path();
    out: dict[str, any] = {};
    if not os.path.isfile(path) {
        return out;
    }
    try {
        with open(path, "r", encoding="utf-8") as fh {
            parsed: any = json.load(fh);
        }
        if isinstance(parsed, dict) {
            out = parsed;
        }
    } except Exception {}
    return out;
}

impl mcp_auth_save(store: dict[str, any]) -> bool {
    path: str = mcp_auth_path();
    parent: str = os.path.dirname(path);
    try {
        if parent and not os.path.isdir(parent) {
            os.makedirs(parent, exist_ok=True);
        }
        with open(path, "w", encoding="utf-8") as fh {
            json.dump(store, fh, indent=2);
            fh.write("\n");
        }
        try {
            os.chmod(path, 0o600);
        } except Exception {}
        return True;
    } except Exception {
        return False;
    }
}

impl mcp_auth_find(name: str, url: str = "") -> tuple[str, dict[str, any]] {
    store: dict[str, any] = mcp_auth_load();
    if url {
        key: str = mcp_auth_key(name, url);
        ent: any = store.get(key);
        if isinstance(ent, dict) {
            return (key, ent);
        }
        legacy: any = store.get(url);
        if isinstance(legacy, dict) {
            return (url, legacy);
        }
    }
    for k in store.keys() {
        ks: str = str(k);
        if ks.startswith(str(name) + "|") {
            ent2: any = store.get(k);
            if isinstance(ent2, dict) {
                return (ks, ent2);
            }
        }
    }
    return ("", {});
}

impl mcp_auth_state(name: str, url: str = "") -> dict[str, any] {
    found: tuple[str, dict[str, any]] = mcp_auth_find(name, url);
    return found[1];
}

impl mcp_auth_put(name: str, url: str, state: dict[str, any]) -> bool {
    key: str = mcp_auth_key(name, url);
    store: dict[str, any] = mcp_auth_load();
    store[key] = state;
    legacy: any = store.get(url);
    if isinstance(legacy, dict) {
        store.pop(url, None);
    }
    return mcp_auth_save(store);
}

impl mcp_auth_clear(name: str) -> int {
    store: dict[str, any] = mcp_auth_load();
    victims: list[str] = [];
    for k in store.keys() {
        ks: str = str(k);
        if ks.startswith(str(name) + "|") or ("|" not in ks and ks.startswith("http")) {
            ent: any = store.get(k);
            if isinstance(ent, dict) {
                stored_name: str = "";
                if isinstance(ent.get("server"), str) {
                    stored_name = str(ent.get("server", ""));
                }
                if ks.startswith(str(name) + "|") or stored_name == name {
                    victims.append(ks);
                }
            }
        }
    }
    for victim in victims {
        store.pop(victim, None);
    }
    if not victims {
        return 0;
    }
    mcp_auth_save(store);
    return len(victims);
}

impl mcp_auth_tokens(name: str, url: str = "") -> dict[str, any] {
    state: dict[str, any] = mcp_auth_state(name, url);
    raw: any = state.get("tokens");
    if isinstance(raw, dict) {
        return raw;
    }
    return {};
}

impl mcp_auth_expired(tokens: dict[str, any]) -> bool {
    if not tokens {
        return True;
    }
    raw: any = tokens.get("expires_at");
    if not isinstance(raw, (int, float)) {
        return False;
    }
    return float(raw) - 30.0 <= time.time();
}

impl mcp_auth_header(name: str, url: str = "") -> str {
    tokens: dict[str, any] = mcp_auth_tokens(name, url);
    if not tokens {
        return "";
    }
    if mcp_auth_expired(tokens) {
        err: str = mcp_auth_refresh(name, url);
        if err {
            return "";
        }
        tokens = mcp_auth_tokens(name, url);
    }
    access: str = str(tokens.get("access_token", ""));
    if not access {
        return "";
    }
    token_type: str = str(tokens.get("token_type", "Bearer"));
    if not token_type {
        token_type = "Bearer";
    }
    return token_type + " " + access;
}

impl mcp_http_post_json(
    url: str, body: dict[str, any], headers: dict[str, str], timeout_s: float
) -> dict[str, any] {
    out: dict[str, any] = {"status": 0, "json": {}, "headers": {}, "error": ""};
    data: bytes = json.dumps(body).encode("utf-8");
    req_headers: dict[str, str] = {
        "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
    };
    for (k, v) in headers.items() {
        req_headers[str(k)] = str(v);
    }
    req = urllib.request.Request(url, data=data, headers=req_headers, method="POST");
    try {
        resp: any = None;
        raw: bytes = b"";
        with released() {
            resp = urllib.request.urlopen(req, timeout=timeout_s);
            raw = resp.read();
        }
        out["status"] = int(resp.status);
        hdrs: dict[str, str] = {};
        for (hk, hv) in resp.headers.items() {
            hdrs[str(hk).lower()] = str(hv);
        }
        out["headers"] = hdrs;
        if raw {
            try {
                parsed: any = json.loads(raw.decode("utf-8", "replace"));
                if isinstance(parsed, dict) {
                    out["json"] = parsed;
                }
            } except Exception {}
        }
    } except urllib.error.HTTPError as he {
        out["status"] = int(he.code);
        hdrs2: dict[str, str] = {};
        try {
            for (hk2, hv2) in he.headers.items() {
                hdrs2[str(hk2).lower()] = str(hv2);
            }
        } except Exception {}
        out["headers"] = hdrs2;
        try {
            raw2: bytes = he.read();
            parsed2: any = json.loads(raw2.decode("utf-8", "replace"));
            if isinstance(parsed2, dict) {
                out["json"] = parsed2;
            }
        } except Exception {}
    } except Exception as exc {
        out["error"] = str(exc);
    }
    return out;
}

impl mcp_http_get_json(url: str, headers: dict[str, str], timeout_s: float) -> dict[str, any] {
    out: dict[str, any] = {"status": 0, "json": {}, "headers": {}, "error": ""};
    req_headers: dict[str, str] = {"Accept": "application/json"};
    for (k, v) in headers.items() {
        req_headers[str(k)] = str(v);
    }
    req = urllib.request.Request(url, headers=req_headers, method="GET");
    try {
        resp: any = None;
        raw: bytes = b"";
        with released() {
            resp = urllib.request.urlopen(req, timeout=timeout_s);
            raw = resp.read();
        }
        out["status"] = int(resp.status);
        hdrs: dict[str, str] = {};
        for (hk, hv) in resp.headers.items() {
            hdrs[str(hk).lower()] = str(hv);
        }
        out["headers"] = hdrs;
        try {
            parsed: any = json.loads(raw.decode("utf-8", "replace"));
            if isinstance(parsed, dict) {
                out["json"] = parsed;
            }
        } except Exception {}
    } except urllib.error.HTTPError as he {
        out["status"] = int(he.code);
        hdrs2: dict[str, str] = {};
        try {
            for (hk2, hv2) in he.headers.items() {
                hdrs2[str(hk2).lower()] = str(hv2);
            }
        } except Exception {}
        out["headers"] = hdrs2;
    } except Exception as exc {
        out["error"] = str(exc);
    }
    return out;
}

impl mcp_probe_auth(url: str, timeout_s: float = MCP_OAUTH_TIMEOUT_S) -> dict[str, any] {
    out: dict[str, any] = {"status": 0, "needs_auth": False, "resource_metadata": "", "error": ""};
    body: dict[str, any] = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "initialize",
        "params": {
            "protocolVersion": "2025-06-18",
            "capabilities": {},
            "clientInfo": {"name": "jackal", "version": "1"},
        },
    };
    res: dict[str, any] = mcp_http_post_json(url, body, {}, timeout_s);
    out["status"] = int(res.get("status", 0));
    out["error"] = str(res.get("error", ""));
    if int(res.get("status", 0)) == 401 {
        out["needs_auth"] = True;
        headers: any = res.get("headers", {});
        www: str = "";
        if isinstance(headers, dict) {
            www = str(headers.get("www-authenticate", ""));
        }
        m = re.search('resource_metadata="([^"]+)"', www);
        if m {
            out["resource_metadata"] = str(m.group(1));
        } else {
            parsed_url: any = urllib.parse.urlparse(url);
            base: str = str(parsed_url.scheme) + "://" + str(parsed_url.netloc);
            out["resource_metadata"] = base + "/.well-known/oauth-protected-resource";
        }
    }
    return out;
}

impl mcp_oauth_metadata(url: str, timeout_s: float = MCP_OAUTH_TIMEOUT_S) -> dict[str, any] {
    out: dict[str, any] = {
        "ok": False,
        "error": "",
        "authorization_endpoint": "",
        "token_endpoint": "",
        "registration_endpoint": "",
        "scopes": [],
        "resource": "",
    };
    probe: dict[str, any] = mcp_probe_auth(url, timeout_s);
    if not probe.get("needs_auth") {
        out["error"] = "server does not ask for a login (status " + str(probe.get("status", 0)) + ")";
        return out;
    }
    meta_url: str = str(probe.get("resource_metadata", ""));
    if not meta_url {
        out["error"] = "no protected-resource metadata advertised";
        return out;
    }
    meta: dict[str, any] = mcp_http_get_json(meta_url, {}, timeout_s);
    if int(meta.get("status", 0)) != 200 {
        out["error"] = "protected-resource metadata failed: HTTP " + str(meta.get("status", 0));
        return out;
    }
    meta_json: any = meta.get("json", {});
    auth_servers: list[str] = [];
    if isinstance(meta_json, dict) {
        raw_as: any = meta_json.get("authorization_servers");
        if isinstance(raw_as, list) {
            for a in raw_as {
                auth_servers.append(str(a));
            }
        }
    }
    auth_server: str = "";
    if auth_servers {
        auth_server = auth_servers[0];
    } else {
        parsed_url: any = urllib.parse.urlparse(url);
        auth_server = str(parsed_url.scheme) + "://" + str(parsed_url.netloc);
    }
    candidates: list[str] = [
        auth_server.rstrip("/") + "/.well-known/oauth-authorization-server",
        auth_server.rstrip("/") + "/.well-known/openid-configuration",
    ];
    chosen: dict[str, any] = {};
    for cand in candidates {
        got: dict[str, any] = mcp_http_get_json(str(cand), {}, timeout_s);
        got_json: any = got.get("json", {});
        if isinstance(got_json, dict) and got_json.get("authorization_endpoint") {
            chosen = got_json;
            break;
        }
    }
    if not chosen {
        out["error"] = "authorization-server metadata is not published by " + auth_server;
        return out;
    }
    out["ok"] = True;
    out["authorization_endpoint"] = str(chosen.get("authorization_endpoint", ""));
    out["token_endpoint"] = str(chosen.get("token_endpoint", ""));
    out["registration_endpoint"] = str(chosen.get("registration_endpoint", ""));
    scopes: list[str] = [];
    raw_scopes: any = chosen.get("scopes_supported");
    if isinstance(raw_scopes, list) {
        for s in raw_scopes {
            scopes.append(str(s));
        }
    }
    out["scopes"] = scopes;
    if isinstance(meta_json, dict) {
        out["resource"] = str(meta_json.get("resource", ""));
    } else {
        out["resource"] = "";
    }
    out["auth_server"] = auth_server;
    return out;
}

impl _mcp_tokens_from(raw: dict[str, any]) -> dict[str, any] {
    out: dict[str, any] = {};
    access: str = str(raw.get("access_token", ""));
    if access {
        out["access_token"] = access;
    }
    refresh_token: str = str(raw.get("refresh_token", ""));
    if refresh_token {
        out["refresh_token"] = refresh_token;
    }
    token_type: str = str(raw.get("token_type", "Bearer"));
    if token_type {
        out["token_type"] = token_type;
    }
    scope: str = str(raw.get("scope", ""));
    if scope {
        out["scope"] = scope;
    }
    raw_expires: any = raw.get("expires_in");
    if isinstance(raw_expires, (int, float)) {
        out["expires_at"] = time.time() + float(raw_expires);
    }
    return out;
}

impl _mcp_token_exchange(endpoint: str, form: dict[str, str]) -> dict[str, any] {
    out: dict[str, any] = {"ok": False, "error": "", "tokens": {}};
    if not endpoint {
        out["error"] = "no token endpoint";
        return out;
    }
    data: bytes = urllib.parse.urlencode(form).encode("utf-8");
    req = urllib.request.Request(
        endpoint,
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"},
        method="POST",
    );
    try {
        resp: any = None;
        raw: bytes = b"";
        with released() {
            resp = urllib.request.urlopen(req, timeout=MCP_OAUTH_TIMEOUT_S);
            raw = resp.read();
        }
        parsed: any = json.loads(raw.decode("utf-8", "replace"));
        if not isinstance(parsed, dict) or not parsed.get("access_token") {
            out["error"] = "token endpoint returned no access_token";
            return out;
        }
        out["ok"] = True;
        out["tokens"] = _mcp_tokens_from(parsed);
    } except urllib.error.HTTPError as he {
        detail: str = "";
        try {
            detail = he.read().decode("utf-8", "replace")[:200];
        } except Exception {}
        out["error"] = "HTTP " + str(he.code) + " " + detail;
    } except Exception as exc {
        out["error"] = str(exc);
    }
    return out;
}

impl _mcp_store_tokens(name: str, url: str, raw: dict[str, any], state: dict[str, any]) -> bool {
    merged: dict[str, any] = {};
    existing: any = state.get("tokens");
    if isinstance(existing, dict) {
        for (k, v) in existing.items() {
            merged[str(k)] = v;
        }
    }
    fresh: dict[str, any] = _mcp_tokens_from(raw);
    for (k2, v2) in fresh.items() {
        merged[str(k2)] = v2;
    }
    state["tokens"] = merged;
    return mcp_auth_put(name, url, state);
}

impl mcp_auth_refresh(name: str, url: str = "") -> str {
    state: dict[str, any] = mcp_auth_state(name, url);
    if not state {
        return "no stored credentials for " + name;
    }
    tokens: dict[str, any] = mcp_auth_tokens(name, url);
    refresh_token: str = str(tokens.get("refresh_token", ""));
    if not refresh_token {
        return "no refresh token for " + name + " (run /mcp login " + name + ")";
    }
    client: any = state.get("client", {});
    token_endpoint: str = "";
    if isinstance(state.get("token_endpoint"), str) {
        token_endpoint = str(state.get("token_endpoint", ""));
    }
    if not token_endpoint {
        return "no token endpoint stored for " + name + " (run /mcp login " + name + ")";
    }
    form: dict[str, str] = {
        "grant_type": "refresh_token",
        "refresh_token": refresh_token,
    };
    if isinstance(client, dict) {
        client_id: str = str(client.get("client_id", ""));
        if client_id {
            form["client_id"] = client_id;
        }
        secret: str = str(client.get("client_secret", ""));
        if secret {
            form["client_secret"] = secret;
        }
    }
    data: bytes = urllib.parse.urlencode(form).encode("utf-8");
    req = urllib.request.Request(
        token_endpoint,
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"},
        method="POST",
    );
    try {
        resp: any = None;
        raw: bytes = b"";
        with released() {
            resp = urllib.request.urlopen(req, timeout=MCP_OAUTH_TIMEOUT_S);
            raw = resp.read();
        }
        parsed: any = json.loads(raw.decode("utf-8", "replace"));
        if not isinstance(parsed, dict) {
            return "token refresh returned no json";
        }
        _mcp_store_tokens(name, url, parsed, state);
        return "";
    } except Exception as exc {
        return "token refresh failed: " + str(exc);
    }
}

impl mcp_login_begin(
    name: str, url: str, open_browser: bool = True, timeout_s: float = 300.0
) -> dict[str, any] {
    out: dict[str, any] = {"ok": False, "url": "", "error": "", "callback": ""};
    meta: dict[str, any] = mcp_oauth_metadata(url);
    if not bool(meta.get("ok", False)) {
        out["error"] = str(meta.get("error", "oauth discovery failed"));
        return out;
    }
    srv: any = socket.socket(socket.AF_INET, socket.SOCK_STREAM);
    try {
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
        srv.bind(("127.0.0.1", 0));
        srv.listen(1);
    } except Exception as exc {
        srv.close();
        out["error"] = "cannot open the loopback callback: " + str(exc);
        return out;
    }
    port: int = int(srv.getsockname()[1]);
    redirect_uri: str = "http://127.0.0.1:" + str(port) + "/callback";
    client: dict[str, any] = {};
    client_id: str = "";
    reg_endpoint: str = str(meta.get("registration_endpoint", ""));
    if reg_endpoint {
        reg_body: dict[str, any] = {
            "client_name": "jackal",
            "redirect_uris": [redirect_uri],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        };
        reg: dict[str, any] = mcp_http_post_json(reg_endpoint, reg_body, {}, MCP_OAUTH_TIMEOUT_S);
        reg_json: any = reg.get("json", {});
        if isinstance(reg_json, dict) and reg_json.get("client_id") {
            client = reg_json;
            client_id = str(reg_json.get("client_id", ""));
        }
    }
    if not client_id {
        srv.close();
        out["error"] = "authorization server does not support dynamic client registration";
        return out;
    }
    verifier: str = secrets.token_urlsafe(48);
    challenge: str = (
        base64.urlsafe_b64encode(hashlib.sha256(verifier.encode("utf-8")).digest())
        .decode("utf-8")
        .rstrip("=")
    );
    state_token: str = secrets.token_urlsafe(16);
    scopes: list[str] = [
        str(s) for s in meta.get("scopes", []) if isinstance(meta.get("scopes"), list)
    ];
    params: dict[str, str] = {
        "response_type": "code",
        "client_id": client_id,
        "redirect_uri": redirect_uri,
        "code_challenge": challenge,
        "code_challenge_method": "S256",
        "state": state_token,
    };
    resource: str = str(meta.get("resource", ""));
    if resource {
        params["resource"] = resource;
    }
    if scopes {
        params["scope"] = " ".join(scopes);
    }
    auth_url: str = str(meta.get("authorization_endpoint", "")) + "?" + urllib.parse.urlencode(params);
    out["ok"] = True;
    out["url"] = auth_url;
    out["callback"] = redirect_uri;
    token_endpoint: str = str(meta.get("token_endpoint", ""));
    MCP_LOGIN_STATE[name] = {"state": "pending", "message": "", "url": auth_url};

    def finish {
        info: dict[str, any] = {"state": "error", "message": ""};
        try {
            srv.settimeout(timeout_s);
            conn: any = None;
            try {
                with released() {
                    (conn, _addr) = srv.accept();
                }
            } except Exception as exc {
                info["message"] = "sign-in timed out or was cancelled (" + str(exc) + ")";
                MCP_LOGIN_STATE[name] = info;
                try {
                    srv.close();
                } except Exception {}
                return;
            }
            raw: bytes = b"";
            try {
                with released() {
                    raw = conn.recv(65536);
                }
            } except Exception {}
            text: str = raw.decode("utf-8", "replace");
            line: str = text.split("\n")[0];
            if "\r\n" in text {
                line = text.split("\r\n")[0];
            }
            path: str = "";
            parts: list[str] = line.split(" ");
            if len(parts) >= 2 {
                path = str(parts[1]);
            }
            query: dict[str, list[str]] = urllib.parse.parse_qs(urllib.parse.urlparse(path).query);
            code: str = "";
            got_state: str = "";
            err: str = "";
            if "code" in query and query["code"] {
                code = str(query["code"][0]);
            }
            if "state" in query and query["state"] {
                got_state = str(query["state"][0]);
            }
            if "error" in query and query["error"] {
                err = str(query["error"][0]);
            }
            body_text: str = "jackal: sign-in complete, you can close this tab";
            if err {
                body_text = "jackal: sign-in failed: " + err;
            }
            payload: bytes = body_text.encode("utf-8");
            try {
                conn.sendall(
                    b"HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\n"
                    + b"Content-Length: "
                    + str(len(payload)).encode("utf-8")
                    + b"\r\nConnection: close\r\n\r\n"
                    + payload
                );
            } except Exception {}
            try {
                conn.close();
            } except Exception {}
            try {
                srv.close();
            } except Exception {}
            if err {
                info["message"] = "sign-in failed: " + err;
                MCP_LOGIN_STATE[name] = info;
                return;
            }
            if not code {
                info["message"] = "sign-in callback carried no code";
                MCP_LOGIN_STATE[name] = info;
                return;
            }
            if got_state and got_state != state_token {
                info["message"] = "sign-in callback state mismatch";
                MCP_LOGIN_STATE[name] = info;
                return;
            }
            form: dict[str, str] = {
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": redirect_uri,
                "client_id": client_id,
                "code_verifier": verifier,
            };
            secret: str = str(client.get("client_secret", ""));
            if secret {
                form["client_secret"] = secret;
            }
            if resource {
                form["resource"] = resource;
            }
            exchange: dict[str, any] = _mcp_token_exchange(token_endpoint, form);
            if not bool(exchange.get("ok", False)) {
                info["message"] = "token exchange failed: " + str(exchange.get("error", ""));
                MCP_LOGIN_STATE[name] = info;
                return;
            }
            state_obj: dict[str, any] = {
                "server": name,
                "url": url,
                "client": client,
                "token_endpoint": token_endpoint,
                "authorization_endpoint": str(meta.get("authorization_endpoint", "")),
                "scopes": scopes,
                "resource": resource,
                "tokens": exchange.get("tokens", {}),
                "signed_in_at": time.time(),
            };
            mcp_auth_put(name, url, state_obj);
            info["state"] = "done";
            info["message"] = "signed in to " + name;
            MCP_LOGIN_STATE[name] = info;
        } except Exception as exc2 {
            MCP_LOGIN_STATE[name] = {"state": "error", "message": "sign-in failed: " + str(exc2)};
        }
    }

    start_session_thread(finish, (), "jackal-mcp-login");
    if open_browser {
        try {
            opened: bool = False;
            with released() {
                opened = bool(webbrowser.open(auth_url));
            }
            if not opened {
                out["callback"] = redirect_uri;
            }
        } except Exception {}
    }
    return out;
}

impl mcp_login_poll(name: str) -> dict[str, any] {
    raw: any = MCP_LOGIN_STATE.get(name);
    if not isinstance(raw, dict) {
        return {"state": "", "message": ""};
    }
    state: str = str(raw.get("state", ""));
    message: str = str(raw.get("message", ""));
    if state == "done" or state == "error" {
        MCP_LOGIN_STATE.pop(name, None);
    }
    return {"state": state, "message": message};
}

impl mcp_login_pending -> list[str] {
    out: list[str] = [];
    for name in MCP_LOGIN_STATE.keys() {
        raw: any = MCP_LOGIN_STATE.get(name);
        if isinstance(raw, dict) and str(raw.get("state", "")) == "pending" {
            out.append(str(name));
        }
    }
    out.sort();
    return out;
}

impl mcp_login_blocking(
    name: str, url: str, open_browser: bool = True, timeout_s: float = 300.0
) -> str {
    began: dict[str, any] = mcp_login_begin(name, url, open_browser, timeout_s);
    if not bool(began.get("ok", False)) {
        return "! mcp: " + str(began.get("error", "sign-in could not start"));
    }
    deadline: float = time.time() + timeout_s + 5.0;
    while time.time() < deadline {
        polled: dict[str, any] = mcp_login_poll(name);
        state: str = str(polled.get("state", ""));
        if state == "done" {
            return "mcp: " + str(polled.get("message", "signed in"));
        }
        if state == "error" {
            return "! mcp: " + str(polled.get("message", "sign-in failed"));
        }
        pause(0.2);
    }
    MCP_LOGIN_STATE.pop(name, None);
    return "! mcp: sign-in for " + name + " timed out";
}

impl mcp_logout(name: str) -> str {
    removed: int = mcp_auth_clear(name);
    if removed == 0 {
        return "! mcp: no stored login for " + name;
    }
    return "mcp: signed out of " + name;
}
