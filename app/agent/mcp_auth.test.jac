import json;
import from .sync { pause, released, start_session_thread }
import os;
import shutil;
import socket;
import tempfile;
import threading;
import time;
import urllib.parse;
import urllib.request;

import from .mcp_auth {
    MCP_LOGIN_STATE,
    mcp_auth_clear,
    mcp_auth_header,
    mcp_auth_load,
    mcp_auth_path,
    mcp_auth_state,
    mcp_login_begin,
    mcp_login_blocking,
    mcp_login_poll,
    mcp_logout,
    mcp_auth_put,
    mcp_oauth_metadata,
    mcp_probe_auth
}

obj FakeAuthServer {
    has port: int = 0,
        code: str = "code-42",
        access: str = "tok-1",
        refresh: str = "ref-1",
        stop: bool = False,
        srv: any = None,
        thread: any = None,
        requests: list[str] = [];
}

def _read_request(conn: any) -> tuple[str, dict[str, str], str];
def _serve_one(fa: FakeAuthServer, conn: any);
def _accept_loop(fa: FakeAuthServer);
def start_fake_auth_server -> FakeAuthServer;
def stop_fake_auth_server(fa: FakeAuthServer);

impl _read_request(conn: any) -> tuple[str, dict[str, str], str] {
    buf: bytes = b"";
    while b"\r\n\r\n" not in buf {
        chunk: bytes = conn.recv(65536);
        if not chunk {
            break;
        }
        buf = buf + chunk;
    }
    text: str = buf.decode("utf-8", "replace");
    if "\r\n\r\n" not in text {
        return ("", {}, "");
    }
    idx: int = text.find("\r\n\r\n");
    head: str = text[:idx];
    body: str = text[idx + 4:];
    lines: list[str] = head.split("\r\n");
    request_line: str = str(lines[0]) if lines else "";
    headers: dict[str, str] = {};
    for line in lines[1:] {
        colon: int = str(line).find(":");
        if colon > 0 {
            headers[str(line)[:colon].strip().lower()] = str(line)[colon + 1:].strip();
        }
    }
    want: str = str(headers.get("content-length", "0"));
    length: int = int(want) if want.isdigit() else 0;
    while len(body.encode("utf-8")) < length {
        chunk2: bytes = conn.recv(65536);
        if not chunk2 {
            break;
        }
        body = body + chunk2.decode("utf-8", "replace");
    }
    return (request_line, headers, body);
}

impl _serve_one(fa: FakeAuthServer, conn: any) {
    try {
        (request_line, headers, body) = _read_request(conn);
    } except Exception {
        try {
            conn.close();
        } except Exception {}
        return;
    }
    if not request_line {
        try {
            conn.close();
        } except Exception {}
        return;
    }
    parts: list[str] = request_line.split(" ");
    method: str = str(parts[0]) if parts else "";
    target: str = str(parts[1]) if len(parts) > 1 else "/";
    parsed: any = urllib.parse.urlparse(target);
    path: str = str(parsed.path);
    query: dict[str, list[str]] = urllib.parse.parse_qs(str(parsed.query));
    fa.requests.append(method + " " + path);
    base: str = "http://127.0.0.1:" + str(fa.port);
    status: str = "200 OK";
    extra_headers: list[str] = ["Content-Type: application/json"];
    payload: str = "{}";
    if path == "/mcp" {
        status = "401 Unauthorized";
        extra_headers = [
            "WWW-Authenticate: Bearer resource_metadata=\"" + base + "/.well-known/oauth-protected-resource\""
        ];
        payload = "{}";
    } elif path == "/.well-known/oauth-protected-resource" {
        payload = json.dumps(
            {"resource": base + "/mcp", "authorization_servers": [base]}
        );
    } elif path == "/.well-known/oauth-authorization-server" {
        payload = json.dumps(
            {
                "issuer": base,
                "authorization_endpoint": base + "/authorize",
                "token_endpoint": base + "/token",
                "registration_endpoint": base + "/register",
                "scopes_supported": ["mcp"],
            }
        );
    } elif path == "/register" {
        payload = json.dumps({"client_id": "test-client", "client_secret": "test-secret"});
    } elif path == "/authorize" {
        redirect_uri: str = str(query.get("redirect_uri", [""])[0]);
        state: str = str(query.get("state", [""])[0]);
        status = "302 Found";
        extra_headers = [
            "Location: " + redirect_uri + "?code=" + fa.code + "&state=" + state
        ];
        payload = "";
    } elif path == "/token" {
        payload = json.dumps(
            {
                "access_token": fa.access,
                "token_type": "Bearer",
                "expires_in": 3600,
                "refresh_token": fa.refresh,
                "scope": "mcp",
            }
        );
    } else {
        status = "404 Not Found";
        payload = "{}";
    }
    body_bytes: bytes = payload.encode("utf-8");
    head_text: str = "HTTP/1.1 " + status + "\r\n";
    for h in extra_headers {
        head_text += str(h) + "\r\n";
    }
    head_text += "Content-Length: " + str(len(body_bytes)) + "\r\n";
    head_text += "Connection: close\r\n\r\n";
    try {
        conn.sendall(head_text.encode("utf-8") + body_bytes);
    } except Exception {}
    try {
        conn.close();
    } except Exception {}
}

impl _accept_loop(fa: FakeAuthServer) {
    while not fa.stop {
        conn: any = None;
        try {
            with released() {
                (conn, _addr) = fa.srv.accept();
            }
        } except Exception {
            break;
        }
        if conn is not None {
            _serve_one(fa, conn);
        }
    }
}

impl start_fake_auth_server -> FakeAuthServer {
    fa = FakeAuthServer();
    srv: any = socket.socket(socket.AF_INET, socket.SOCK_STREAM);
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
    srv.bind(("127.0.0.1", 0));
    srv.listen(8);
    fa.srv = srv;
    fa.port = int(srv.getsockname()[1]);
    fa.thread = start_session_thread(_accept_loop, (fa, ));
    return fa;
}

impl stop_fake_auth_server(fa: FakeAuthServer) {
    fa.stop = True;
    try {
        fa.srv.close();
    } except Exception {}
}

def _enter_env -> tuple[str, any] {
    base: str = tempfile.mkdtemp(prefix="jackal-mcp-auth-");
    agent_dir: str = os.path.join(base, "agent");
    os.makedirs(agent_dir, exist_ok=True);
    old: any = os.environ.get("JACKAL_AGENT_DIR");
    os.environ["JACKAL_AGENT_DIR"] = agent_dir;
    return (base, old);
}

def _leave_env(base: str, old: any) {
    if old is None {
        os.environ.pop("JACKAL_AGENT_DIR", None);
    } else {
        os.environ["JACKAL_AGENT_DIR"] = str(old);
    }
    shutil.rmtree(base, ignore_errors=True);
}

test "oauth discovery reads protected resource metadata" {
    base_and_old = _enter_env();
    fa = start_fake_auth_server();
    try {
        url: str = "http://127.0.0.1:" + str(fa.port) + "/mcp";
        probe: dict[str, any] = mcp_probe_auth(url, 5.0);
        assert bool(probe.get("needs_auth", False)), str(probe);
        assert ".well-known/oauth-protected-resource" in str(probe.get("resource_metadata", "")), str(probe);

        meta: dict[str, any] = mcp_oauth_metadata(url, 5.0);
        assert bool(meta.get("ok", False)), str(meta);
        assert str(meta.get("token_endpoint", "")).endswith("/token"), str(meta);
        assert str(meta.get("registration_endpoint", "")).endswith("/register"), str(meta);
        assert "mcp" in [str(s) for s in meta.get("scopes", [])], str(meta);
    } finally {
        stop_fake_auth_server(fa);
        _leave_env(base_and_old[0], base_and_old[1]);
    }
}

test "oauth login stores tokens that mcp_auth_header replays" {
    base_and_old = _enter_env();
    fa = start_fake_auth_server();
    name: str = "docs";
    try {
        url: str = "http://127.0.0.1:" + str(fa.port) + "/mcp";
        began: dict[str, any] = mcp_login_begin(name, url, False, 20.0);
        assert bool(began.get("ok", False)), str(began);
        auth_url: str = str(began.get("url", ""));
        assert auth_url.startswith("http://127.0.0.1:"), auth_url;
        assert "code_challenge_method=S256" in auth_url, auth_url;

        with released() {
            resp: any = urllib.request.urlopen(auth_url, timeout=10.0);
            resp.read();
            resp.close();
        }

        deadline: float = time.time() + 15.0;
        state: str = "";
        while time.time() < deadline {
            polled: dict[str, any] = mcp_login_poll(name);
            state = str(polled.get("state", ""));
            if state == "done" {
                break;
            }
            if state == "error" {
                assert False, str(polled.get("message", ""));
            }
            pause(0.1);
        }
        assert state == "done", state;

        assert os.path.isfile(mcp_auth_path()), mcp_auth_path();
        tokens: any = mcp_auth_state(name, url).get("tokens", {});
        assert isinstance(tokens, dict), str(tokens);
        assert str(tokens.get("access_token", "")) == "tok-1", str(tokens);
        header: str = mcp_auth_header(name, url);
        assert header == "Bearer tok-1", header;

        out: str = mcp_logout(name);
        assert "signed out of docs" in out, out;
        assert mcp_auth_header(name, url) == "", "token survived logout";
        assert mcp_auth_clear(name) == 0, "clear reported work after logout";
    } finally {
        MCP_LOGIN_STATE.pop(name, None);
        stop_fake_auth_server(fa);
        _leave_env(base_and_old[0], base_and_old[1]);
    }
}

test "expired tokens refresh before the header is built" {
    base_and_old = _enter_env();
    fa = start_fake_auth_server();
    name: str = "docs";
    try {
        url: str = "http://127.0.0.1:" + str(fa.port) + "/mcp";
        state: dict[str, any] = {
            "server": name,
            "url": url,
            "token_endpoint": "http://127.0.0.1:" + str(fa.port) + "/token",
            "client": {"client_id": "test-client"},
            "tokens": {
                "access_token": "old",
                "refresh_token": "ref-1",
                "token_type": "Bearer",
                "expires_at": time.time() - 120.0,
            },
        };
        mcp_auth_put(name, url, state);
        header: str = mcp_auth_header(name, url);
        assert header == "Bearer tok-1", header;
        stored: dict[str, any] = mcp_auth_load();
        found: bool = False;
        for k in stored.keys() {
            ent: any = stored.get(k);
            if isinstance(ent, dict) and str(ent.get("server", "")) == name {
                found = True;
                toks: any = ent.get("tokens", {});
                assert isinstance(toks, dict), str(toks);
                assert str(toks.get("refresh_token", "")) == "ref-1", str(toks);
            }
        }
        assert found, str(stored);
    } finally {
        stop_fake_auth_server(fa);
        _leave_env(base_and_old[0], base_and_old[1]);
    }
}

test "login of a server that needs no login is refused" {
    base_and_old = _enter_env();
    try {
        url: str = "http://127.0.0.1:9/none";
        began: dict[str, any] = mcp_login_begin("ghost", url, False, 2.0);
        assert not bool(began.get("ok", False)), str(began);
        assert str(began.get("error", "")), "no error text";
        assert MCP_LOGIN_STATE.get("ghost") is None, str(MCP_LOGIN_STATE);
    } finally {
        _leave_env(base_and_old[0], base_and_old[1]);
    }
}
