impl path_to_uri(path: str) -> str {
    return "file://" + urllib.parse.quote(os.path.abspath(path));
}

impl uri_to_path(uri: str) -> str {
    if not uri.startswith("file://") {
        return uri;
    }
    return urllib.parse.unquote(urllib.parse.urlparse(uri).path);
}

impl utf16_col(line_text: str, col: int) -> int {
    return len(line_text[:max(col, 0)].encode("utf-16-le")) // 2;
}

impl codepoint_col(line_text: str, col16: int) -> int {
    units = 0;
    idx = 0;
    while idx < len(line_text) and units < col16 {
        units += 2 if ord(line_text[idx]) > 0xFFFF else 1;
        idx += 1;
    }
    return idx;
}

impl read_message(stream: any) -> dict[str, any] | None {
    length = -1;
    while True {
        line = stream.readline();
        if not line {
            return None;
        }
        line = line.strip();
        if not line {
            if length >= 0 {
                break;
            }
            continue;
        }
        (key, _, value) = line.decode("ascii", "replace").partition(":");
        if key.strip().lower() == "content-length" {
            length = int(value.strip());
        }
    }
    body = b"";
    while len(body) < length {
        chunk = stream.read(length - len(body));
        if not chunk {
            return None;
        }
        body += chunk;
    }
    try {
        parsed = json.loads(body.decode("utf-8"));
    } except Exception {
        return {};
    }
    return parsed if isinstance(parsed, dict) else {};
}

impl apply_text_edits(text: str, edits: list[dict[str, any]]) -> str {
    lines = text.split("\n");
    starts: list[int] = [];
    offset = 0;
    for ln in lines {
        starts.append(offset);
        offset += len(ln) + 1;
    }
    spans: list[tuple[int, int, int, str]] = [];
    for (idx, edit) in enumerate(edits) {
        rng = edit.get("range") or {};
        bounds: list[int] = [];
        for pos in [rng.get("start") or {}, rng.get("end") or {}] {
            line = int(pos.get("line", -1));
            if line < 0 or line > len(lines) {
                raise ValueError(f"edit position out of range: line {line}");
            }
            bounds.append(len(text) if line == len(lines) else starts[line] + codepoint_col(lines[line], int(pos.get("character", 0))));
        }
        if bounds[1] < bounds[0] {
            raise ValueError("edit range end precedes start");
        }
        spans.append((bounds[0], bounds[1], idx, str(edit.get("newText", ""))));
    }
    spans.sort();
    for i in range(1, len(spans)) {
        if spans[i][0] < spans[i - 1][1] {
            raise ValueError("overlapping text edits");
        }
    }
    out = text;
    for span in reversed(spans) {
        out = out[:span[0]] + span[3] + out[span[1]:];
    }
    return out;
}

impl lsp_config -> dict[str, any] {
    section: any = _read_json(user_settings_path()).get("lsp");
    user: dict[str, any] = section if isinstance(section, dict) else {};
    cfg: dict[str, any] = {
        "enabled": user.get("enabled", True) is not False,
        "timeoutMs": DEFAULT_TIMEOUT_MS,
        "diagnosticsOnEdit": user.get("diagnosticsOnEdit", True) is not False,
        "servers": user.get("servers") if isinstance(user.get("servers"), dict) else {},
        "disabled": []
    };
    project = _read_json(project_settings_path(os.getcwd())).get("lsp");
    sources = [user, project] if isinstance(project, dict) else [user];
    for src in sources {
        if isinstance(src.get("timeoutMs"), int) and src["timeoutMs"] > 0 {
            cfg["timeoutMs"] = min(60000, src["timeoutMs"]);
        }
        if isinstance(src.get("disabled"), list) {
            cfg["disabled"] = cfg["disabled"] + [str(n) for n in src["disabled"]];
        }
    }
    if isinstance(project, dict) {
        if project.get("enabled") is False {
            cfg["enabled"] = False;
        }
        if project.get("diagnosticsOnEdit") is False {
            cfg["diagnosticsOnEdit"] = False;
        }
    }
    return cfg;
}

impl server_specs -> dict[str, dict[str, any]] {
    cfg = lsp_config();
    specs: dict[str, dict[str, any]] = {};
    for (name, spec) in BUILTIN_SERVERS.items() {
        specs[name] = dict(spec);
    }
    for (name, raw) in cfg["servers"].items() {
        if not isinstance(raw, dict) {
            continue;
        }
        spec = dict(specs.get(name, {}));
        for (k, v) in raw.items() {
            spec[k] = v;
        }
        if isinstance(raw.get("command"), list) and raw["command"] {
            spec["commands"] = [[str(c) for c in raw["command"]]];
        }
        specs[name] = spec;
    }
    for name in list(specs.keys()) {
        if name in cfg["disabled"] or specs[name].get("disabled") is True {
            del specs[name];
        }
    }
    return specs;
}

impl server_for(path: str) -> dict[str, any] | None {
    ext = os.path.splitext(path)[1].lower();
    if not ext {
        return None;
    }
    for (name, spec) in server_specs().items() {
        if ext not in [str(e).lower() for e in (spec.get("extensions") or [])] {
            continue;
        }
        for cmd in spec.get("commands") or [] {
            if cmd and shutil.which(cmd[0]) {
                ids = spec.get("languageIds") or {};
                return {
                    "name": name,
                    "command": list(cmd),
                    "languageId": str(ids.get(ext) or spec.get("languageId") or ext.lstrip(".")),
                    "rootMarkers": list(spec.get("rootMarkers") or []),
                    "initializationOptions": spec.get("initializationOptions")
                };
            }
        }
    }
    return None;
}

impl find_root(path: str, markers: list[str]) -> str {
    cwd = os.path.abspath(os.getcwd());
    cur = os.path.dirname(os.path.abspath(path));
    while True {
        for marker in markers {
            if os.path.exists(os.path.join(cur, marker)) {
                return cur;
            }
        }
        parent = os.path.dirname(cur);
        if cur == cwd or parent == cur {
            break;
        }
        cur = parent;
    }
    full = os.path.abspath(path);
    return cwd if full.startswith(cwd.rstrip("/") + "/") else os.path.dirname(full);
}

impl client_for(spec: dict[str, any], path: str) -> LspClient {
    workspace = find_root(path, spec["rootMarkers"]);
    key = spec["name"] + "\x00" + workspace;
    with _CLIENTS_LOCK {
        client = _CLIENTS.get(key);
        if client is not None and not client.dead {
            return client;
        }
        client = LspClient(name=spec["name"], workspace=workspace);
        timeout_s = max(lsp_config()["timeoutMs"], INIT_TIMEOUT_MS) / 1000.0;
        err = client.start(spec["command"], workspace, spec.get("initializationOptions"), timeout_s);
        if err {
            raise RuntimeError(f"{spec['name']} language server failed: {err}");
        }
        _CLIENTS[key] = client;
        return client;
    }
}

impl open_document(path: str) -> dict[str, any] {
    full = resolve_path(path);
    if not os.path.isfile(full) {
        raise ValueError(f"not a file: {path}");
    }
    spec = server_for(full);
    if spec is None {
        raise ValueError(f"no language server installed or configured for {os.path.basename(full)}");
    }
    with open(full, "r", encoding="utf-8", errors="replace", newline="") as fh {
        text = fh.read();
    }
    client = client_for(spec, full);
    uri = path_to_uri(full);
    seq = client.sync(full, text, spec["languageId"]);
    return {"client": client, "path": full, "uri": uri, "text": text, "seq": seq};
}

impl format_location(loc: dict[str, any]) -> str {
    uri = loc.get("uri") or loc.get("targetUri") or "";
    rng = loc.get("range") or loc.get("targetSelectionRange") or loc.get("targetRange") or {};
    start = rng.get("start") or {};
    path = uri_to_path(uri);
    line = int(start.get("line", 0));
    col16 = int(start.get("character", 0));
    snippet = "";
    col = col16;
    try {
        with open(path, "r", encoding="utf-8", errors="replace") as fh {
            for (i, text) in enumerate(fh) {
                if i == line {
                    snippet = text.rstrip("\n");
                    col = codepoint_col(snippet, col16);
                    break;
                }
            }
        }
    } except Exception {
        snippet = "";
    }
    rel = os.path.relpath(path) if path.startswith(os.getcwd()) else path;
    head = f"{rel}:{line + 1}:{col + 1}";
    return f"{head}: {snippet.strip()[:160]}" if snippet.strip() else head;
}

impl format_diagnostics(path: str, diags: list[dict[str, any]], errors_only: bool) -> list[str] {
    names = {1: "error", 2: "warning", 3: "info", 4: "hint"};
    lines: list[str] = [];
    text_lines: list[str] = [];
    try {
        with open(path, "r", encoding="utf-8", errors="replace") as fh {
            text_lines = fh.read().split("\n");
        }
    } except Exception {
        text_lines = [];
    }
    keyed: list[tuple[int, int, int]] = [];
    for (idx, d) in enumerate(diags) {
        start = (d.get("range") or {}).get("start") or {};
        keyed.append((int(start.get("line", 0)), int(start.get("character", 0)), idx));
    }
    keyed.sort();
    for k in keyed {
        d = diags[k[2]];
        sev = int(d.get("severity") or 1);
        if errors_only and sev != 1 {
            continue;
        }
        start = (d.get("range") or {}).get("start") or {};
        line = int(start.get("line", 0));
        col16 = int(start.get("character", 0));
        col = codepoint_col(text_lines[line], col16) if line < len(text_lines) else col16;
        src = f" [{d['source']}]" if d.get("source") else "";
        msg = str(d.get("message", "")).replace("\n", " ");
        lines.append(f"  {line + 1}:{col + 1} {names.get(sev, 'error')}{src}: {msg}");
    }
    return lines;
}

impl hover_text(contents: any) -> str {
    if contents is None {
        return "";
    }
    if isinstance(contents, str) {
        return contents;
    }
    if isinstance(contents, list) {
        return "\n\n".join([hover_text(c) for c in contents if hover_text(c)]);
    }
    if isinstance(contents, dict) {
        value = str(contents.get("value", ""));
        lang = contents.get("language");
        return f"```{lang}\n{value}\n```" if lang else value;
    }
    return str(contents);
}

impl symbol_lines(items: list[any], depth: int) -> list[str] {
    kinds = [
        "", "file", "module", "namespace", "package", "class", "method", "property",
        "field", "constructor", "enum", "interface", "function", "variable", "constant",
        "string", "number", "boolean", "array", "object", "key", "null", "enummember",
        "struct", "event", "operator", "typeparameter"
    ];
    out: list[str] = [];
    for item in items {
        if not isinstance(item, dict) {
            continue;
        }
        kind_n = int(item.get("kind") or 0);
        kind = kinds[kind_n] if 0 <= kind_n < len(kinds) else "symbol";
        if "location" in item {
            out.append(f"{'  ' * depth}{kind} {item.get('name')} @ {format_location(item['location'])}");
        } else {
            line = int(((item.get("selectionRange") or item.get("range") or {}).get("start") or {}).get("line", 0));
            out.append(f"{'  ' * depth}{kind} {item.get('name')} :{line + 1}");
            out.extend(symbol_lines(item.get("children") or [], depth + 1));
        }
    }
    return out;
}

impl apply_workspace_edit(edit: dict[str, any], client: LspClient) -> str {
    per_file: dict[str, list[dict[str, any]]] = {};
    versions: dict[str, any] = {};
    for change in edit.get("documentChanges") or [] {
        if not isinstance(change, dict) or "kind" in change {
            return "ERROR: rename requires file create/rename/delete operations; not applied";
        }
        uri = (change.get("textDocument") or {}).get("uri", "");
        per_file.setdefault(uri, []).extend(change.get("edits") or []);
        versions[uri] = (change.get("textDocument") or {}).get("version");
    }
    if not edit.get("documentChanges") {
        for (uri, edits) in (edit.get("changes") or {}).items() {
            per_file.setdefault(uri, []).extend(edits or []);
        }
    }
    if not per_file {
        return "ERROR: rename produced no edits";
    }
    changes: list[dict[str, any]] = [];
    for (uri, edits) in per_file.items() {
        if not uri.startswith("file://") {
            return f"ERROR: unsupported edit target {uri}";
        }
        try {
            path = resolve_path(uri_to_path(uri));
            with open(path, "r", encoding="utf-8", newline="") as fh {
                old_text = fh.read();
            }
        } except Exception as e {
            return f"ERROR: {e}";
        }
        doc = client.docs.get(uri);
        if doc is not None and doc["text"] != old_text {
            return f"ERROR: {path} changed since the language server synced it; retry rename";
        }
        want = versions.get(uri);
        if want is not None and (doc is None or doc["version"] != want) {
            return f"ERROR: stale document version for {path}; retry rename";
        }
        try {
            new_text = apply_text_edits(old_text, [e for e in edits if isinstance(e, dict)]);
        } except ValueError as e {
            return f"ERROR: {path}: {e}";
        }
        if new_text != old_text {
            changes.append({"path": path, "old_text": old_text, "new_text": new_text, "count": len(edits)});
        }
    }
    if not changes {
        return "ERROR: rename produced no changes";
    }
    result = atomic_replace_files(changes);
    if str(result).startswith("ERROR") {
        return str(result);
    }
    for c in changes {
        doc = client.docs.get(path_to_uri(c["path"]));
        if doc is not None {
            client.sync(c["path"], c["new_text"], doc["languageId"]);
        }
    }
    total = sum([c["count"] for c in changes]);
    listing = "\n".join([f"  {os.path.relpath(c['path'])}: {c['count']} edit(s)" for c in changes]);
    return f"Renamed: {total} edit(s) in {len(changes)} file(s)\n{listing}";
}

impl lsp_parameters -> dict[str, any] {
    return {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": LSP_ACTIONS, "description": "LSP operation to run."},
            "path": {"type": "string", "description": "File path; optional for status and workspace symbols."},
            "line": {"type": "integer", "description": "1-based line for position actions."},
            "character": {"type": "integer", "description": "1-based column for position actions."},
            "query": {"type": "string", "description": "Workspace symbol query when no path is given."},
            "new_name": {"type": "string", "description": "New identifier for rename; edits are applied atomically."},
            "timeout_ms": {"type": "integer", "description": "Request timeout override in milliseconds."}
        },
        "required": ["action"]
    };
}

impl lsp_tool(args: dict[str, any]) -> str {
    action = str(args.get("action") or "");
    if action not in LSP_ACTIONS {
        return f"ERROR: action must be one of {', '.join(LSP_ACTIONS)}";
    }
    cfg = lsp_config();
    if not cfg["enabled"] {
        return "ERROR: LSP is disabled by config";
    }
    timeout_s = min(60000, max(1, int(args.get("timeout_ms") or cfg["timeoutMs"]))) / 1000.0;
    if action == "status" {
        with _CLIENTS_LOCK {
            running = [f"  {c.name} ({c.workspace})" for c in _CLIENTS.values() if not c.dead];
        }
        avail = [n for (n, s) in server_specs().items() if any([cmd and shutil.which(cmd[0]) for cmd in s.get("commands") or []])];
        return "Available: " + (", ".join(sorted(avail)) or "none") + "\nRunning:\n" + ("\n".join(running) or "  none");
    }
    path = str(args.get("path") or "");
    if action == "symbols" and not path {
        query = str(args.get("query") or "");
        with _CLIENTS_LOCK {
            clients = [c for c in _CLIENTS.values() if not c.dead];
        }
        if not clients {
            return "ERROR: no running language server; pass path to start one";
        }
        found: list[str] = [];
        for c in clients {
            resp = c.request("workspace/symbol", {"query": query}, timeout_s);
            if "error" not in resp {
                found.extend(symbol_lines(resp.get("result") or [], 0));
            }
        }
        return "\n".join(found[:MAX_RESULTS]) or "No symbols found";
    }
    if not path {
        return "ERROR: path is required";
    }
    try {
        doc = open_document(path);
    } except Exception as e {
        return f"ERROR: {e}";
    }
    client = doc["client"];
    uri = doc["uri"];
    if action == "diagnostics" {
        if not client.wait_diagnostics(uri, doc["seq"], timeout_s) {
            return "ERROR: no diagnostics received before timeout";
        }
        lines = format_diagnostics(doc["path"], client.diagnostics.get(uri, []), False);
        return f"{len(lines)} diagnostic(s) in {os.path.relpath(doc['path'])}" + ("\n" + "\n".join(lines[:MAX_RESULTS]) if lines else "");
    }
    if action == "symbols" {
        resp = client.request("textDocument/documentSymbol", {"textDocument": {"uri": uri}}, timeout_s);
        if "error" in resp {
            return f"ERROR: {resp['error']}";
        }
        return "\n".join(symbol_lines(resp.get("result") or [], 0)[:MAX_RESULTS]) or "No symbols found";
    }
    try {
        line = int(args.get("line") or 0) - 1;
        col = int(args.get("character") or 0) - 1;
    } except Exception {
        return "ERROR: line and character must be integers";
    }
    text_lines = doc["text"].split("\n");
    if line < 0 or line >= len(text_lines) or col < 0 or col > len(text_lines[line]) {
        return f"ERROR: position {line + 1}:{col + 1} is outside {os.path.relpath(doc['path'])}";
    }
    params: dict[str, any] = {
        "textDocument": {"uri": uri},
        "position": {"line": line, "character": utf16_col(text_lines[line], col)}
    };
    if action == "rename" {
        new_name = str(args.get("new_name") or "").strip();
        if not new_name {
            return "ERROR: new_name is required for rename";
        }
        params["newName"] = new_name;
        resp = client.request("textDocument/rename", params, timeout_s);
        if "error" in resp {
            return f"ERROR: {resp['error']}";
        }
        if not isinstance(resp.get("result"), dict) {
            return "ERROR: symbol cannot be renamed here";
        }
        return apply_workspace_edit(resp["result"], client);
    }
    if action == "hover" {
        resp = client.request("textDocument/hover", params, timeout_s);
        if "error" in resp {
            return f"ERROR: {resp['error']}";
        }
        return hover_text((resp.get("result") or {}).get("contents")).strip() or "No hover information";
    }
    if action == "references" {
        params["context"] = {"includeDeclaration": True};
    }
    resp = client.request(f"textDocument/{action}", params, timeout_s);
    if "error" in resp {
        return f"ERROR: {resp['error']}";
    }
    result = resp.get("result");
    locs = result if isinstance(result, list) else ([result] if isinstance(result, dict) else []);
    out = [format_location(l) for l in locs[:MAX_RESULTS] if isinstance(l, dict)];
    if not out {
        return f"No {action} results";
    }
    more = f"\n... {len(locs) - MAX_RESULTS} more" if len(locs) > MAX_RESULTS else "";
    return f"{len(locs)} {action} result(s)\n" + "\n".join(out) + more;
}

impl diagnostics_for_edit(path: str) -> str {
    try {
        cfg = lsp_config();
        if not cfg["enabled"] or not cfg["diagnosticsOnEdit"] {
            return "";
        }
        full = resolve_path(path);
        if not os.path.isfile(full) or server_for(full) is None {
            return "";
        }
        doc = open_document(full);
        client = doc["client"];
        if not client.wait_diagnostics(doc["uri"], doc["seq"], cfg["timeoutMs"] / 1000.0) {
            return "";
        }
        lines = format_diagnostics(full, client.diagnostics.get(doc["uri"], []), True);
    } except Exception {
        return "";
    }
    if not lines {
        return "";
    }
    more = f"\n  ... {len(lines) - MAX_EDIT_DIAGNOSTICS} more" if len(lines) > MAX_EDIT_DIAGNOSTICS else "";
    return f"LSP errors in {os.path.relpath(full)}:\n" + "\n".join(lines[:MAX_EDIT_DIAGNOSTICS]) + more;
}

impl stop_language_servers {
    with _CLIENTS_LOCK {
        clients = list(_CLIENTS.values());
        _CLIENTS.clear();
    }
    for c in clients {
        c.stop();
    }
}

impl LspClient.start(command: list[str], workspace: str, init_options: any, timeout_s: float) -> str {
    self.lock = threading.Lock();
    self.diag_cond = threading.Condition();
    self.command = list(command);
    env = _jac_child_env();
    try {
        self.proc = subprocess.Popen(
            command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            cwd=workspace,
            env=env,
            start_new_session=True
        );
    } except Exception as e {
        self.dead = True;
        return str(e);
    }
    threading.Thread(target=self.reader, daemon=True).start();
    params: dict[str, any] = {
        "processId": os.getpid(),
        "clientInfo": {"name": "jackal"},
        "rootUri": path_to_uri(workspace),
        "rootPath": workspace,
        "workspaceFolders": [{"uri": path_to_uri(workspace), "name": os.path.basename(workspace) or workspace}],
        "capabilities": {
            "general": {"positionEncodings": ["utf-16"]},
            "workspace": {"workspaceEdit": {"documentChanges": True}, "configuration": True, "workspaceFolders": True, "symbol": {}},
            "textDocument": {
                "synchronization": {"didSave": True},
                "publishDiagnostics": {"versionSupport": True},
                "hover": {"contentFormat": ["markdown", "plaintext"]},
                "definition": {"linkSupport": True},
                "implementation": {"linkSupport": True},
                "references": {},
                "documentSymbol": {"hierarchicalDocumentSymbolSupport": True},
                "rename": {"prepareSupport": False}
            }
        }
    };
    if init_options is not None {
        params["initializationOptions"] = init_options;
    }
    resp = self.request("initialize", params, timeout_s);
    if "error" in resp {
        self.stop();
        return str(resp["error"]);
    }
    self.capabilities = (resp.get("result") or {}).get("capabilities") or {};
    self.notify("initialized", {});
    return "";
}

impl LspClient.send(msg: dict[str, any]) -> bool {
    if self.dead or self.proc is None {
        return False;
    }
    msg["jsonrpc"] = "2.0";
    body = json.dumps(msg).encode("utf-8");
    try {
        with self.lock {
            self.proc.stdin.write(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body);
            self.proc.stdin.flush();
        }
    } except Exception {
        self.dead = True;
        return False;
    }
    return True;
}

impl LspClient.notify(method: str, params: any) -> bool {
    return self.send({"method": method, "params": params});
}

impl LspClient.request(method: str, params: any, timeout_s: float) -> dict[str, any] {
    with self.lock {
        rid = self.next_id;
        self.next_id += 1;
        slot: dict[str, any] = {"event": threading.Event(), "response": None};
        self.pending[rid] = slot;
    }
    if not self.send({"id": rid, "method": method, "params": params}) {
        self.pending.pop(rid, None);
        return {"error": f"{self.name} language server is not running"};
    }
    done = slot["event"].wait(timeout_s);
    self.pending.pop(rid, None);
    if not done {
        self.notify("$/cancelRequest", {"id": rid});
        return {"error": f"{method} timed out after {int(timeout_s * 1000)}ms"};
    }
    resp = slot["response"] or {};
    if resp.get("error") is not None {
        err = resp["error"];
        return {"error": str(err.get("message", err)) if isinstance(err, dict) else str(err)};
    }
    return {"result": resp.get("result")};
}

impl LspClient.reader {
    while True {
        try {
            msg = read_message(self.proc.stdout);
        } except Exception {
            msg = None;
        }
        if msg is None {
            break;
        }
        self.handle(msg);
    }
    self.dead = True;
    for slot in list(self.pending.values()) {
        slot["response"] = {"error": {"message": f"{self.name} language server exited"}};
        slot["event"].set();
    }
    with self.diag_cond {
        self.diag_cond.notify_all();
    }
}

impl LspClient.handle(msg: dict[str, any]) {
    method = msg.get("method");
    if method is None {
        slot = self.pending.get(msg.get("id"));
        if slot is not None {
            slot["response"] = msg;
            slot["event"].set();
        }
        return;
    }
    if "id" in msg {
        if method == "workspace/configuration" {
            items = (msg.get("params") or {}).get("items") or [];
            values: list[any] = [None for _ in items];
            self.send({"id": msg["id"], "result": values});
        } elif method in ["window/workDoneProgress/create", "client/registerCapability", "client/unregisterCapability", "window/showMessageRequest"] {
            self.send({"id": msg["id"], "result": None});
        } elif method == "workspace/workspaceFolders" {
            self.send({"id": msg["id"], "result": [{"uri": path_to_uri(self.workspace), "name": os.path.basename(self.workspace)}]});
        } else {
            self.send({"id": msg["id"], "error": {"code": -32601, "message": f"unsupported: {method}"}});
        }
        return;
    }
    if method == "textDocument/publishDiagnostics" {
        params = msg.get("params") or {};
        uri = str(params.get("uri", ""));
        with self.diag_cond {
            self.diagnostics[uri] = [d for d in params.get("diagnostics") or [] if isinstance(d, dict)];
            self.diag_seq[uri] = self.diag_seq.get(uri, 0) + 1;
            self.diag_cond.notify_all();
        }
    }
}

impl LspClient.sync(path: str, text: str, language_id: str) -> int {
    uri = path_to_uri(path);
    doc = self.docs.get(uri);
    if doc is not None and doc["text"] == text {
        return -1;
    }
    with self.diag_cond {
        seq = self.diag_seq.get(uri, 0);
    }
    if doc is None {
        self.docs[uri] = {"version": 1, "text": text, "languageId": language_id};
        self.notify("textDocument/didOpen", {"textDocument": {"uri": uri, "languageId": language_id, "version": 1, "text": text}});
    } else {
        doc["version"] += 1;
        doc["text"] = text;
        self.notify("textDocument/didChange", {"textDocument": {"uri": uri, "version": doc["version"]}, "contentChanges": [{"text": text}]});
        self.notify("textDocument/didSave", {"textDocument": {"uri": uri}});
    }
    return seq;
}

impl LspClient.wait_diagnostics(uri: str, since: int, timeout_s: float) -> bool {
    target = max(since, 0) + 1;
    deadline = time.monotonic() + timeout_s;
    with self.diag_cond {
        while self.diag_seq.get(uri, 0) < target and not self.dead {
            remaining = deadline - time.monotonic();
            if remaining <= 0 {
                return False;
            }
            self.diag_cond.wait(remaining);
        }
        if self.dead and self.diag_seq.get(uri, 0) < target {
            return False;
        }
        settle_until = min(deadline, time.monotonic() + DIAG_SETTLE_MS / 1000.0);
        while time.monotonic() < settle_until and not self.dead {
            seen = self.diag_seq.get(uri, 0);
            self.diag_cond.wait(settle_until - time.monotonic());
            if self.diag_seq.get(uri, 0) == seen {
                break;
            }
            settle_until = min(deadline, time.monotonic() + DIAG_SETTLE_MS / 1000.0);
        }
    }
    return True;
}

impl LspClient.stop {
    if self.proc is None {
        self.dead = True;
        return;
    }
    if not self.dead {
        self.request("shutdown", None, 1.0);
        self.notify("exit", None);
    }
    self.dead = True;
    try {
        self.proc.wait(timeout=1.0);
    } except Exception {
        self.proc.kill();
        try {
            self.proc.wait(timeout=1.0);
        } except Exception {}
    }
}
