import os;
import json;
import base64;
import hashlib;
import tempfile;
import shutil;
import urllib.parse;
import from .anthropic_login {
    anthropic_begin,
    anthropic_parse_pasted,
    anthropic_finish,
    anthropic_headers,
    _anthropic_record,
    _anthropic_refresh_scope,
}

def _with_agent_dir(body: any) {
    tmp = tempfile.mkdtemp(prefix="jackal-anthropic-test-");
    saved_dir = os.environ.get("JACKAL_AGENT_DIR");
    saved_key = os.environ.pop("ANTHROPIC_API_KEY", None);
    os.environ["JACKAL_AGENT_DIR"] = tmp;
    try {
        body(os.path.join(tmp, "auth.json"));
    } finally {
        if saved_dir is None {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        } else {
            os.environ["JACKAL_AGENT_DIR"] = saved_dir;
        }
        if saved_key is not None {
            os.environ["ANTHROPIC_API_KEY"] = saved_key;
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

def _write_auth(path: str, data: dict[str, any]) {
    fh = open(path, "w");
    try {
        json.dump(data, fh);
    } finally {
        fh.close();
    }
}

test "begin builds a PKCE S256 authorize url bound to its state" {
    attempt = anthropic_begin();
    parsed = urllib.parse.urlparse(attempt["url"]);
    query = dict(urllib.parse.parse_qsl(parsed.query));
    assert parsed.netloc == "claude.ai";
    assert query["state"] == attempt["state"];
    assert query["code"] == "true";
    assert query["redirect_uri"] == attempt["redirect_uri"];
    assert "user:inference" in query["scope"].split();
    expected = base64.urlsafe_b64encode(
        hashlib.sha256(attempt["verifier"].encode("ascii")).digest()
    ).decode("ascii").rstrip("=");
    assert query["code_challenge"] == expected;
    assert anthropic_begin()["state"] != attempt["state"];
}

test "pasted redirect url, code#state and bare code all parse" {
    assert anthropic_parse_pasted(
        "http://localhost:54545/callback?code=abc&state=xyz", "s"
    ) == ("abc", "xyz");
    assert anthropic_parse_pasted("  abc#xyz \n", "s") == ("abc", "xyz");
    assert anthropic_parse_pasted("abc", "s") == ("abc", "s");
    assert anthropic_parse_pasted("http://h/cb?state=xyz", "s")[0] == "";
}

test "finish rejects mismatched state and unstarted attempts without saving" {
    def check(path: str) {
        attempt = anthropic_begin();
        assert anthropic_finish(attempt, "abc#wrong") != "";
        assert anthropic_finish(attempt, "   ") != "";
        assert anthropic_finish({}, "abc") != "";
        assert not os.path.exists(path);
    }
    _with_agent_dir(check);
}

test "headers use a fresh oauth token with betas and never leak api key" {
    def check(path: str) {
        os.environ["ANTHROPIC_API_KEY"] = "sk-env";
        _write_auth(path, {
            "anthropic": {
                "type": "oauth",
                "access": "tok",
                "refresh": "r",
                "expires": 9999999999999,
            },
        });
        headers = anthropic_headers();
        assert headers["authorization"] == "Bearer tok";
        assert "oauth-2025-04-20" in headers["anthropic-beta"];
        assert headers["anthropic-version"];
        assert "x-api-key" not in headers;
        os.environ.pop("ANTHROPIC_API_KEY", None);
    }
    _with_agent_dir(check);
}

test "headers fall back to stored then env api key and fail when unconfigured" {
    def check(path: str) {
        failed = False;
        try {
            anthropic_headers();
        } except ValueError {
            failed = True;
        }
        assert failed;
        os.environ["ANTHROPIC_API_KEY"] = "sk-env";
        assert anthropic_headers()["x-api-key"] == "sk-env";
        _write_auth(path, {"anthropic": {"type": "api_key", "key": "sk-stored"}});
        headers = anthropic_headers();
        assert headers["x-api-key"] == "sk-stored";
        assert "authorization" not in headers;
        os.environ.pop("ANTHROPIC_API_KEY", None);
    }
    _with_agent_dir(check);
}

test "token records keep identity, org only at login, and reject partial responses" {
    tokens = {
        "access_token": "a",
        "refresh_token": "r",
        "expires_in": 60,
        "account": {"uuid": "acc", "email_address": "e@x"},
        "organization": {"uuid": "org", "name": "Org"},
    };
    login = _anthropic_record(tokens, {}, True);
    assert login["type"] == "oauth" and login["orgId"] == "org" and login["email"] == "e@x";
    renewed = _anthropic_record(
        {"access_token": "b", "refresh_token": "s", "expires_in": 60, "organization": {"uuid": "new"}},
        login,
        False,
    );
    assert renewed["orgId"] == "org" and renewed["access"] == "b";
    rejected = False;
    try {
        _anthropic_record({"access_token": "a", "expires_in": 60}, {}, True);
    } except ValueError {
        rejected = True;
    }
    assert rejected;
}

test "refresh scope falls back to an older grant's own scopes" {
    assert "user:plugins" in _anthropic_refresh_scope("").split();
    assert _anthropic_refresh_scope("user:profile user:inference") == "user:profile user:inference";
}
