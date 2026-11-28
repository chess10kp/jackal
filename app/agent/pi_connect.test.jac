import os;
import json;
import base64;
import shutil;
import tempfile;

def _write_json(path: str, data: dict[str, any]) {
    fh: any = open(path, "w", encoding="utf-8");
    fh.write(json.dumps(data));
    fh.close();
}

def _with_pi_env(tmp: str) {
    os.environ["JACKAL_AGENT_DIR"] = os.path.join(tmp, "jackal");
    os.environ["PI_CODING_AGENT_DIR"] = os.path.join(tmp, "pi");
    os.makedirs(os.environ["JACKAL_AGENT_DIR"], exist_ok=True);
    os.makedirs(os.environ["PI_CODING_AGENT_DIR"], exist_ok=True);
}

test "connect adopts pi credentials and reports where they came from" {
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-connect-");
    try {
        _with_pi_env(tmp);
        _write_json(os.path.join(os.environ["PI_CODING_AGENT_DIR"], "auth.json"), {
            "deepseek": {"type": "api_key", "key": "sk-pi-deepseek"},
        });
        _write_json(os.path.join(os.environ["PI_CODING_AGENT_DIR"], "settings.json"), {
            "defaultProvider": "deepseek",
            "defaultModel": "deepseek-chat",
        });
        result = connect_from_pi();
        adopted: list[str] = list(result.get("adopted", []));
        assert "deepseek" in adopted, str(adopted);
        assert str(result.get("default_model", "")) == "deepseek/deepseek-chat", str(result);
        text = format_connect_report(result);
        assert "reusing pi credentials: deepseek" in text, text;
        assert "pi default model: deepseek/deepseek-chat" in text, text;
        assert "auth=" in text, text;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_jackal {
            os.environ["JACKAL_AGENT_DIR"] = saved_jackal;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}

test "connect drops jackal copies of credentials pi already owns" {
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-prune-");
    try {
        _with_pi_env(tmp);
        _write_json(os.path.join(os.environ["PI_CODING_AGENT_DIR"], "auth.json"), {
            "deepseek": {"type": "api_key", "key": "sk-pi-deepseek"},
        });
        mine_path = os.path.join(os.environ["JACKAL_AGENT_DIR"], "auth.json");
        _write_json(mine_path, {
            "deepseek": {"type": "api_key", "key": "sk-jackal-deepseek"},
            "groq": {"type": "api_key", "key": "sk-jackal-groq"},
        });
        pruned = prune_duplicate_credentials();
        assert pruned == ["deepseek"], str(pruned);
        left: dict[str, any] = json.loads(open(mine_path, encoding="utf-8").read());
        assert "deepseek" not in left, str(left);
        assert "groq" in left, "jackal-only entries stay: " + str(left);
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_jackal {
            os.environ["JACKAL_AGENT_DIR"] = saved_jackal;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}

test "connect reports a missing pi configuration instead of pretending" {
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-nopi-");
    try {
        _with_pi_env(tmp);
        result = connect_from_pi();
        assert list(result.get("present", [])) == [], str(result);
        text = format_connect_report(result);
        assert text.startswith("no pi configuration found"), text;
        assert "PI_CODING_AGENT_DIR" in text, text;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_jackal {
            os.environ["JACKAL_AGENT_DIR"] = saved_jackal;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}

test "pi_connected sees pi credentials and ignores other providers" {
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-piconn-");
    try {
        _with_pi_env(tmp);
        _write_json(os.path.join(os.environ["PI_CODING_AGENT_DIR"], "auth.json"), {
            "zai": {"type": "api_key", "key": "sk-pi-zai"},
        });
        assert pi_connected("zai"), "zai comes from pi";
        assert not pi_connected("deepseek"), "deepseek is not in pi";
        assert not pi_connected(""), "empty provider is never connected";
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_jackal {
            os.environ["JACKAL_AGENT_DIR"] = saved_jackal;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}

test "connect imports pi's ChatGPT oauth login into the account store" {
    saved_jackal = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-oauth-");
    try {
        _with_pi_env(tmp);
        claims: dict[str, any] = {
            "sub": "user-123",
            "email": "dev@example.com",
            "scope": "openid chatgpt.tokens.use.direct",
            "https://api.openai.com/auth": {"chatgpt_account_id": "acct-9"},
        };
        payload = base64.urlsafe_b64encode(json.dumps(claims).encode("utf-8")).decode("ascii");
        payload = payload.rstrip("=");
        access = "header." + payload + ".sig";
        _write_json(os.path.join(os.environ["PI_CODING_AGENT_DIR"], "auth.json"), {
            "openai": {
                "type": "oauth",
                "access": access,
                "refresh": "refresh-token",
                "expires": 4102444800000,
                "clientId": "oaiapp_test",
                "scopes": ["chatgpt.tokens.use.direct", "openid"],
            },
        });
        imported = import_pi_accounts("provider");
        assert imported == ["openai"], str(imported);
        store: any = json.loads(
            open(os.path.join(os.environ["JACKAL_AGENT_DIR"], "openai-accounts.json")).read()
        );
        record: any = store["accounts"][store["active"]];
        assert record["refresh"] == "refresh-token", str(record.get("refresh"));
        assert record["client_id"] == "oaiapp_test", str(record.get("client_id"));
        assert record["subject"] == "user-123", str(record.get("subject"));
        assert record["email"] == "dev@example.com", str(record.get("email"));
        assert "chatgpt.tokens.use.direct" in record["scopes"], str(record.get("scopes"));
        assert import_pi_accounts("provider") == [], "an existing active account is kept";
        result = connect_from_pi();
        assert list(result.get("accounts", [])) == ["openai"], str(result);
        text = format_connect_report(result);
        assert "pi's ChatGPT login" in text, text;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_jackal {
            os.environ["JACKAL_AGENT_DIR"] = saved_jackal;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}
