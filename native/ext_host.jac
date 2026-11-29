import json;
import os;
import subprocess;
import sys;

glob HOST_CAPS: list[str] = [
    "tools",
    "cancel",
    "commands",
    "session_hooks",
    "providers",
    "interactive_ui",
];

glob PROTOCOL: int = 1;

obj ExtUI {
    has notes: list[any] = [];
    has has_ui: bool = False;

    def notify(text: any, level: any = "info") -> None {
        self.notes.append({"text": str(text), "level": str(level)});
    }

    def dialog(method: str, payload: any = None) -> any {
        self.notes.append({"text": "ui." + method + " is not available to a native extension", "level": "warn"});
        return None;
    }

    def select(*args: any, **kwargs: any) -> any {
        return self.dialog("select", args[0] if args else None);
    }

    def confirm(*args: any, **kwargs: any) -> any {
        return self.dialog("confirm", args[0] if args else None);
    }

    def input(*args: any, **kwargs: any) -> any {
        return self.dialog("input", args[0] if args else None);
    }

    def setStatus(*args: any, **kwargs: any) -> None {
        self.dialog("setStatus");
    }

    def setFooter(*args: any, **kwargs: any) -> None {
        self.dialog("setFooter");
    }

    def setTitle(*args: any, **kwargs: any) -> None {
        self.dialog("setTitle");
    }
}

obj ExtCtx {
    has ui: any = None;
    has cwd: str = "";
    has has_ui: bool = False;
    has mode: str = "interactive";
    has session_name: str = "";
    has model: str = "";
    has thinking_level: str = "off";
    has ctx_live: any = None;

    def notify(text: any, level: any = "info") -> None {
        if self.ui is not None {
            self.ui.notify(text, level);
        }
    }
}

obj NativePi {
    has owner: str = "";
    has tools: dict[str, any] = {};
    has commands: dict[str, any] = {};
    has listeners: dict[str, list[any]] = {};
    has providers: dict[str, any] = {};
    has shortcuts: list[any] = [];
    has flags: dict[str, any] = {};
    has messages: list[any] = [];
    has entries: list[any] = [];
    has session_name: str = "";
    has model_request: str = "";
    has thinking_request: str = "";
    has active_tools: list[any] = [];
    has errors: list[any] = [];

    def registerTool(spec: any) -> None {
        if isinstance(spec, dict) and str(spec.get("name", "")) {
            self.tools[str(spec["name"])] = spec;
        } else {
            self.errors.append("registerTool needs {name, execute}");
        }
    }

    def registerCommand(name: str, opts: any = None) -> None {
        self.commands[str(name)] = opts if isinstance(opts, dict) else {};
    }

    def on(event: str, handler: any) -> None {
        key = str(event);
        if key not in self.listeners {
            self.listeners[key] = [];
        }
        self.listeners[key].append(handler);
    }

    def registerProvider(name: str, cfg: any = None) -> None {
        self.providers[str(name)] = cfg if isinstance(cfg, dict) else {};
    }

    def registerShortcut(combo: str, opts: any = None) -> None {
        self.shortcuts.append({"key": str(combo), "opts": opts if isinstance(opts, dict) else {}});
    }

    def registerFlag(name: str, opts: any = None) -> None {
        self.flags[str(name)] = opts if isinstance(opts, dict) else {};
    }

    def getSessionName -> str {
        return self.session_name;
    }

    def setSessionName(name: str) -> None {
        self.session_name = str(name);
    }

    def sendMessage(msg: any, opts: any = None) -> None {
        self.messages.append(msg);
    }

    def sendUserMessage(text: any, opts: any = None) -> None {
        self.messages.append({"role": "user", "content": str(text)});
    }

    def appendEntry(custom_type: str, data: any = None) -> None {
        self.entries.append({"customType": str(custom_type), "data": data});
    }

    def getActiveTools -> list[any] {
        if self.active_tools {
            return list(self.active_tools);
        }
        return [str(n) for n in self.tools];
    }

    def setActiveTools(names: any) -> None {
        self.active_tools = [str(n) for n in names] if isinstance(names, list) else [];
    }

    def getAllTools -> list[any] {
        return [str(n) for n in self.tools];
    }

    def setModel(model: any) -> bool {
        self.model_request = str(model if not isinstance(model, dict) else model.get("id", model.get("name", "")));
        return True;
    }

    def setThinkingLevel(level: str) -> None {
        self.thinking_request = str(level);
    }

    def exec(cmd: str, args: any = None, opts: any = None) -> dict[str, any] {
        argv = [str(cmd)];
        if isinstance(args, list) {
            argv.extend([str(a) for a in args]);
        }
        try {
            proc = subprocess.run(argv, capture_output=True, text=True, timeout=30);
            return {
                "code": int(proc.returncode),
                "stdout": proc.stdout,
                "stderr": proc.stderr,
            };
        } except Exception as e {
            return {"code": -1, "stdout": "", "stderr": str(e)};
        }
    }

    def events -> dict[str, any] {
        return {};
    }

    def tool_schemas -> list[any] {
        out: list[any] = [];
        for name in sorted(self.tools) {
            spec = self.tools[name];
            params = spec.get("parameters", {"type": "object", "properties": {}}) if isinstance(spec, dict) else {};
            out.append(
                {
                    "name": str(name),
                    "description": str(spec.get("description", "")) if isinstance(spec, dict) else "",
                    "parameters": params,
                }
            );
        }
        return out;
    }

    def command_schemas -> list[any] {
        out: list[any] = [];
        for name in sorted(self.commands) {
            opts = self.commands[name];
            out.append(
                {
                    "name": str(name),
                    "description": str(opts.get("description", "")) if isinstance(opts, dict) else "",
                }
            );
        }
        return out;
    }
}

def _settle(value: any) -> any {
    kind = type(value).__name__;
    if kind in ("coroutine", "CoroutineType", "generator", "async_generator", "AsyncGeneratorType") {
        raise RuntimeError(
            "native extension handler is async: the native host runs handlers synchronously"
        );
    }
    return value;
}

def _reply(base: dict[str, any], kind: str, payload: any, tool_id: str = "") -> None {
    env = {
        "version": 1,
        "session_id": str(base.get("session_id", "")),
        "request_id": str(base.get("request_id", "")),
        "turn_id": str(base.get("turn_id", "")),
        "tool_id": tool_id or str(base.get("tool_id", "")),
        "sequence": int(base.get("sequence", 0)),
        "correlation_id": str(base.get("correlation_id", "")),
        "kind": kind,
        "payload": payload if isinstance(payload, dict) else {},
    };
    sys.stdout.write(json.dumps(env) + "\n");
    sys.stdout.flush();
}

def _make_ctx(pi: NativePi, payload: any) -> ExtCtx {
    ui = ExtUI();
    live = payload.get("ctx_live", {}) if isinstance(payload, dict) else {};
    if not isinstance(live, dict) {
        live = {};
    }
    ctx = ExtCtx();
    ctx.ui = ui;
    ctx.has_ui = bool(live.get("has_ui", False));
    ui.has_ui = ctx.has_ui;
    ctx.cwd = str(live.get("cwd", os.getcwd()));
    ctx.mode = str(live.get("mode", "interactive"));
    ctx.model = str(live.get("model", ""));
    ctx.thinking_level = str(live.get("thinking_level", "off"));
    ctx.session_name = pi.session_name;
    ctx.ctx_live = live;
    return ctx;
}

def _error_text(err: any) -> str {
    return str(err);

}

def handle_load(pi: NativePi, activate: any, base: dict[str, any], payload: any) -> None {
    ext_id = str(payload.get("id", ""));
    pi.owner = ext_id;
    pi.tools.clear();
    pi.commands.clear();
    pi.listeners.clear();
    pi.providers.clear();
    pi.shortcuts.clear();
    pi.flags.clear();
    pi.errors.clear();
    ctx = _make_ctx(pi, payload);
    err = "";
    try {
        _settle(activate(pi));
    } except Exception as e {
        err = _error_text(e);
    }
    reply = {
        "id": ext_id,
        "tools": pi.tool_schemas(),
        "commands": pi.command_schemas(),
        "providers": [str(n) for n in pi.providers],
        "shortcuts": pi.shortcuts,
        "transformers": 0,
        "labels": [],
        "caps": HOST_CAPS,
        "compat": "T2-partial",
        "runtime": "jac",
        "messages": pi.messages,
        "entries": pi.entries,
        "session_name": pi.session_name,
    };
    if err {
        reply["error"] = err;
        reply["tools"] = [];
        reply["commands"] = [];
    }
    _reply(base, "ext_loaded", reply);
}

def handle_command(pi: NativePi, base: dict[str, any], payload: any) -> None {
    name = str(payload.get("name", ""));
    args = payload.get("args", "");
    spec = pi.commands.get(name, None);
    if spec is None {
        _reply(base, "cmd_result", {"ok": False, "error": "unknown command " + name});
        return;
    }
    handler = spec.get("handler", None) if isinstance(spec, dict) else None;
    if handler is None {
        _reply(base, "cmd_result", {"ok": False, "error": "command " + name + " has no handler"});
        return;
    }
    ctx = _make_ctx(pi, payload);
    try {
        out = _settle(handler(str(args), ctx));
        _reply(
            base,
            "cmd_result",
            {
                "ok": True,
                "result": "" if out is None else str(out),
                "messages": pi.messages,
                "entries": pi.entries,
                "session_name": pi.session_name,
                "notes": ctx.ui.notes,
            },
        );
    } except Exception as e {
        _reply(base, "cmd_result", {"ok": False, "error": _error_text(e), "notes": ctx.ui.notes});
    }
}

def handle_hook(pi: NativePi, base: dict[str, any], payload: any) -> None {
    event = str(payload.get("event", ""));
    data = payload.get("data", {});
    listeners = pi.listeners.get(event, []);
    results: list[any] = [];
    for listener in listeners {
        ctx = _make_ctx(pi, payload);
        item: dict[str, any] = {"ok": True, "extension_id": pi.owner};
        try {
            out = _settle(listener(data, ctx));
            verdict = out if isinstance(out, dict) else None;
            item["result"] = "" if out is None else str(out);
            item["verdict"] = verdict;
        } except Exception as e {
            item["ok"] = False;
            item["error"] = _error_text(e);
            item["verdict"] = None;
        }
        item["notes"] = ctx.ui.notes;
        results.append(item);
    }
    _reply(
        base,
        "hook_done",
        {
            "event": event,
            "results": results,
            "messages": pi.messages,
            "entries": pi.entries,
            "session_name": pi.session_name,
        },
    );
}

def handle_tool(pi: NativePi, base: dict[str, any], payload: any) -> None {
    name = str(payload.get("name", "")) or str(base.get("tool_id", ""));
    args = payload.get("args", {});
    spec = pi.tools.get(name, None);
    if spec is None {
        _reply(base, "tool_result", {"ok": False, "error": "unknown tool " + name}, tool_id=name);
        return;
    }
    runner = spec.get("execute", None) if isinstance(spec, dict) else None;
    if runner is None {
        _reply(base, "tool_result", {"ok": False, "error": "tool " + name + " has no execute"}, tool_id=name);
        return;
    }
    ctx = _make_ctx(pi, payload);
    try {
        out = _settle(runner(args, ctx));
        text = out if isinstance(out, str) else ("" if out is None else json.dumps(out));
        _reply(
            base,
            "tool_result",
            {
                "ok": True,
                "result": text,
                "notes": ctx.ui.notes,
                "session_name": pi.session_name,
            },
            tool_id=name,
        );
    } except Exception as e {
        _reply(base, "tool_result", {"ok": False, "error": _error_text(e)}, tool_id=name);
    }
}

def run_host(activate: any, ext_id: str = "") -> None {
    pi = NativePi();
    pi.owner = ext_id;
    _reply({"session_id": ""}, "host_hello", {
        "protocol": PROTOCOL,
        "runtime": "jac",
        "caps": HOST_CAPS,
        "compat": "T2-partial",
        "compat_label": "native Jac extension host",
        "ext_id": ext_id,
    });
    while True {
        line = sys.stdin.readline();
        if not line {
            break;
        }
        text = str(line).strip();
        if not text {
            continue;
        }
        try {
            env = json.loads(text);
        } except Exception {
            continue;
        }
        if not isinstance(env, dict) {
            continue;
        }
        kind = str(env.get("kind", ""));
        base = env;
        payload = env.get("payload", {});
        if not isinstance(payload, dict) {
            payload = {};
        }
        if kind == "host_goodbye" {
            _reply(base, "host_goodbye", {"reason": "bye"});
            break;
        } elif kind == "ext_load" {
            handle_load(pi, activate, base, payload);
        } elif kind == "ext_unload" {
            pi.tools.clear();
            pi.commands.clear();
            pi.listeners.clear();
        } elif kind == "cmd_invoke" {
            handle_command(pi, base, payload);
        } elif kind == "hook_fire" {
            handle_hook(pi, base, payload);
        } elif kind == "tool_invoke" {
            handle_tool(pi, base, payload);
        }
    }
}
