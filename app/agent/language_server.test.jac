import json;
import os;
import tempfile;

glob FAKE_LSP_SRC: str = """
import json, sys

inp, out = sys.stdin.buffer, sys.stdout.buffer
docs = {}

def send(obj):
    obj["jsonrpc"] = "2.0"
    body = json.dumps(obj).encode()
    out.write(b"Content-Length: %d\\r\\n\\r\\n" % len(body) + body)
    out.flush()

def read():
    length = None
    while True:
        line = inp.readline()
        if not line:
            return None
        line = line.strip()
        if not line:
            break
        k, _, v = line.decode().partition(":")
        if k.lower() == "content-length":
            length = int(v)
    return json.loads(inp.read(length))

def u16(s):
    return len(s.encode("utf-16-le")) // 2

def publish(uri):
    d = docs[uri]
    diags = []
    for i, line in enumerate(d["text"].split("\\n")):
        if "bad" in line:
            c = u16(line[:line.index("bad")])
            diags.append({"range": {"start": {"line": i, "character": c}, "end": {"line": i, "character": c + 3}}, "severity": 1, "message": "bad token", "source": "fake"})
        if "meh" in line:
            diags.append({"range": {"start": {"line": i, "character": 0}, "end": {"line": i, "character": 1}}, "severity": 2, "message": "meh"})
    send({"method": "textDocument/publishDiagnostics", "params": {"uri": uri, "version": d["version"], "diagnostics": diags}})

while True:
    msg = read()
    if msg is None:
        break
    m, p = msg.get("method"), msg.get("params") or {}
    if m == "initialize":
        send({"id": msg["id"], "result": {"capabilities": {}}})
    elif m == "textDocument/didOpen":
        td = p["textDocument"]
        docs[td["uri"]] = {"text": td["text"], "version": td["version"]}
        publish(td["uri"])
    elif m == "textDocument/didChange":
        docs[p["textDocument"]["uri"]] = {"text": p["contentChanges"][0]["text"], "version": p["textDocument"]["version"]}
        publish(p["textDocument"]["uri"])
    elif m == "textDocument/hover":
        pos = p["position"]
        send({"id": msg["id"], "result": {"contents": {"kind": "markdown", "value": "hover %d:%d" % (pos["line"], pos["character"])}}})
    elif m == "textDocument/definition":
        send({"id": msg["id"], "result": [{"uri": p["textDocument"]["uri"], "range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}}]})
    elif m == "textDocument/references":
        pass
    elif m == "textDocument/rename":
        uri = p["textDocument"]["uri"]
        d = docs[uri]
        edits = []
        for i, line in enumerate(d["text"].split("\\n")):
            start = line.find("foo")
            while start >= 0:
                c = u16(line[:start])
                edits.append({"range": {"start": {"line": i, "character": c}, "end": {"line": i, "character": c + 3}}, "newText": p["newName"]})
                start = line.find("foo", start + 3)
        send({"id": msg["id"], "result": {"documentChanges": [{"textDocument": {"uri": uri, "version": d["version"]}, "edits": edits}]}})
    elif m == "shutdown":
        send({"id": msg["id"], "result": None})
    elif m == "exit":
        break
    elif "id" in msg:
        send({"id": msg["id"], "result": None})
""";

def _fake_env(tmp: str) -> dict[str, str] {
    server = os.path.join(tmp, "fake_lsp.py");
    with open(server, "w") as fh {
        fh.write(FAKE_LSP_SRC);
    }
    agent_dir = os.path.join(tmp, "agent");
    os.makedirs(agent_dir);
    cfg = {"lsp": {"timeoutMs": 3000, "servers": {"fake": {"command": ["python3", server], "extensions": [".fk"], "languageId": "fake"}}}};
    with open(os.path.join(agent_dir, "config.json"), "w") as fh {
        json.dump(cfg, fh);
    }
    return {"JACKAL_AGENT_DIR": agent_dir};
}

def _with_env(env: dict[str, str]) -> dict[str, any] {
    saved: dict[str, any] = {};
    for (k, v) in env.items() {
        saved[k] = os.environ.get(k);
        os.environ[k] = v;
    }
    return saved;
}

def _restore_env(saved: dict[str, any]) {
    for (k, v) in saved.items() {
        if v is None {
            os.environ.pop(k, None);
        } else {
            os.environ[k] = v;
        }
    }
}

test "apply_text_edits uses utf-16 columns and rejects overlaps" {
    text = "a😀foo = foo\nnext";
    edits = [
        {"range": {"start": {"line": 0, "character": 3}, "end": {"line": 0, "character": 6}}, "newText": "bar"},
        {"range": {"start": {"line": 0, "character": 9}, "end": {"line": 0, "character": 12}}, "newText": "bar"},
        {"range": {"start": {"line": 2, "character": 0}, "end": {"line": 2, "character": 0}}, "newText": "!"}
    ];
    assert apply_text_edits(text, edits) == "a😀bar = bar\nnext!", apply_text_edits(text, edits);
    overlap = [
        {"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 4}}, "newText": "x"},
        {"range": {"start": {"line": 0, "character": 3}, "end": {"line": 0, "character": 5}}, "newText": "y"}
    ];
    raised = False;
    try {
        apply_text_edits(text, overlap);
    } except ValueError {
        raised = True;
    }
    assert raised;
    assert utf16_col("a😀b", 2) == 3;
    assert codepoint_col("a😀b", 3) == 2;
}

test "fake server drives diagnostics, hover, definition, timeout and rename" {
    tmp = tempfile.mkdtemp();
    cwd = os.getcwd();
    saved = _with_env(_fake_env(tmp));
    os.chdir(tmp);
    try {
        src = os.path.join(tmp, "main.fk");
        with open(src, "w") as fh {
            fh.write("😀 bad foo\nmeh foo\n");
        }
        diag = lsp_tool({"action": "diagnostics", "path": "main.fk"});
        assert "2 diagnostic(s)" in diag, diag;
        assert "1:3 error [fake]: bad token" in diag, diag;
        assert "2:1 warning: meh" in diag, diag;
        edit_diag = diagnostics_for_edit(src);
        assert "1:3 error [fake]: bad token" in edit_diag and "meh" not in edit_diag, edit_diag;
        assert lsp_tool({"action": "hover", "path": src, "line": 1, "character": 3}) == "hover 0:3";
        assert "main.fk:1:1" in lsp_tool({"action": "definition", "path": src, "line": 1, "character": 1});
        assert "timed out" in lsp_tool({"action": "references", "path": src, "line": 1, "character": 1, "timeout_ms": 200});
        assert "outside" in lsp_tool({"action": "hover", "path": src, "line": 9, "character": 1});
        renamed = lsp_tool({"action": "rename", "path": src, "line": 1, "character": 8, "new_name": "qux"});
        assert renamed.startswith("Renamed: 2 edit(s) in 1 file(s)"), renamed;
        with open(src) as fh {
            assert fh.read() == "😀 bad qux\nmeh qux\n";
        }
        with open(src, "w") as fh {
            fh.write("fine\n");
        }
        assert diagnostics_for_edit(src) == "";
        assert "fake" in lsp_tool({"action": "status"});
    } finally {
        stop_language_servers();
        os.chdir(cwd);
        _restore_env(saved);
    }
}

test "rename refuses when the file changed after sync" {
    tmp = tempfile.mkdtemp();
    cwd = os.getcwd();
    saved = _with_env(_fake_env(tmp));
    os.chdir(tmp);
    try {
        src = os.path.join(tmp, "a.fk");
        with open(src, "w") as fh {
            fh.write("foo\n");
        }
        doc = open_document(src);
        with open(src, "w") as fh {
            fh.write("foo foo\n");
        }
        edit: dict[str, any] = {"changes": {doc["uri"]: [{"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 3}}, "newText": "x"}]}};
        out = apply_workspace_edit(edit, doc["client"]);
        assert out.startswith("ERROR") and "changed" in out, out;
        with open(src) as fh {
            assert fh.read() == "foo foo\n";
        }
    } finally {
        stop_language_servers();
        os.chdir(cwd);
        _restore_env(saved);
    }
}

test "unsupported files and sandbox escapes are fast no-ops or errors" {
    tmp = tempfile.mkdtemp();
    cwd = os.getcwd();
    saved = _with_env(_fake_env(tmp));
    os.chdir(tmp);
    try {
        plain = os.path.join(tmp, "notes.unknownext");
        with open(plain, "w") as fh {
            fh.write("x");
        }
        assert diagnostics_for_edit(plain) == "";
        assert lsp_tool({"action": "hover", "path": plain, "line": 1, "character": 1}).startswith("ERROR: no language server");
        assert lsp_tool({"action": "bogus"}).startswith("ERROR: action");
        inner = os.path.join(tmp, "box");
        os.makedirs(inner);
        saved_box = _with_env({"JACKAL_SANDBOX_ROOT": inner});
        try {
            assert "escapes" in lsp_tool({"action": "diagnostics", "path": os.path.join(tmp, "x.fk")});
            assert diagnostics_for_edit(os.path.join(tmp, "x.fk")) == "";
        } finally {
            _restore_env(saved_box);
        }
        with _CLIENTS_LOCK {
            assert not _CLIENTS;
        }
    } finally {
        stop_language_servers();
        os.chdir(cwd);
        _restore_env(saved);
    }
}
