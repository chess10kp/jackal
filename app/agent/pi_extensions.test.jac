import json;
import os;
import shutil;
import tempfile;
import time;

import from .pi_extensions {
    all_extension_decls,
    discover_pi_extensions,
    merge_extension_decls,
    pi_extension_entry,
    pi_extension_roots
}
import from .extensions { ExtensionDecl }
import from .plugin_bridge_core { create_bridge }
import from .plugin_bridge_host { ensure_node_host, dispose_bridge }
import from .plugin_bridge_extensions { load_extension_path }
import from .tools { default_registry }
import from .registry { get_tool, invoke }

obj _PiEnv {
    has base: str = "",
        pi_dir: str = "",
        jackal_dir: str = "",
        project: str = "",
        old_pi: any = None,
        old_agent: any = None,
        old_cwd: str = "";
}

def _enter_env -> _PiEnv {
    base: str = tempfile.mkdtemp(prefix="jackal-pi-ext-");
    env = _PiEnv(
        base=base,
        pi_dir=os.path.join(base, "pi-agent"),
        jackal_dir=os.path.join(base, "jackal-agent"),
        project=os.path.join(base, "project"),
    );
    os.makedirs(os.path.join(env.pi_dir, "extensions"), exist_ok=True);
    os.makedirs(env.jackal_dir, exist_ok=True);
    os.makedirs(os.path.join(env.project, ".pi", "extensions"), exist_ok=True);
    env.old_pi = os.environ.get("PI_CODING_AGENT_DIR");
    env.old_agent = os.environ.get("JACKAL_AGENT_DIR");
    env.old_cwd = os.getcwd();
    os.environ["PI_CODING_AGENT_DIR"] = env.pi_dir;
    os.environ["JACKAL_AGENT_DIR"] = env.jackal_dir;
    os.chdir(env.project);
    return env;
}

def _leave_env(env: _PiEnv) {
    if env.old_pi is None {
        os.environ.pop("PI_CODING_AGENT_DIR", None);
    } else {
        os.environ["PI_CODING_AGENT_DIR"] = str(env.old_pi);
    }
    if env.old_agent is None {
        os.environ.pop("JACKAL_AGENT_DIR", None);
    } else {
        os.environ["JACKAL_AGENT_DIR"] = str(env.old_agent);
    }
    os.chdir(env.old_cwd);
    shutil.rmtree(env.base, ignore_errors=True);
}

def _write(path: str, text: str) {
    parent: str = os.path.dirname(path);
    if parent and not os.path.isdir(parent) {
        os.makedirs(parent, exist_ok=True);
    }
    fh: any = open(path, "w", encoding="utf-8");
    fh.write(text);
    fh.close();
}

glob TS_EXTENSION_SOURCE: str = 'export default function (pi) {\n'
    + '  pi.registerTool({\n'
    + '    name: "ts_greet",\n'
    + '    label: "TS Greet",\n'
    + '    description: "Greet from a TypeScript extension",\n'
    + '    parameters: {\n'
    + '      type: "object",\n'
    + '      properties: { name: { type: "string" } },\n'
    + '      required: ["name"],\n'
    + '    },\n'
    + '    async execute(_id: string, params: { name?: string }): Promise<any> {\n'
    + '      const who: string = params?.name ?? "world";\n'
    + '      return { content: [{ type: "text", text: `Hi, ${who}!` }] };\n'
    + '    },\n'
    + '  });\n'
    + '}\n';

test "pi extension roots cover the agent dir, pi dir, and project" {
    env = _enter_env();
    try {
        roots = pi_extension_roots(env.project);
        assert os.path.join(env.jackal_dir, "extensions") == roots[0], str(roots);
        assert os.path.join(env.pi_dir, "extensions") == roots[1], str(roots);
        joined: str = "\n".join([str(r) for r in roots]);
        assert os.path.join(env.project, ".pi", "extensions") in joined, joined;
    } finally {
        _leave_env(env);
    }
}

test "discovery accepts files, index dirs, and package.json mains" {
    env = _enter_env();
    try {
        _write(os.path.join(env.pi_dir, "extensions", "solo.ts"), TS_EXTENSION_SOURCE);
        _write(os.path.join(env.pi_dir, "extensions", "bundled", "index.js"), "export default () => {};\n");
        _write(
            os.path.join(env.pi_dir, "extensions", "packaged", "package.json"),
            json.dumps({"name": "packaged", "main": "./dist/run.js"}),
        );
        _write(os.path.join(env.pi_dir, "extensions", "packaged", "dist", "run.js"), "export default () => {};\n");
        _write(os.path.join(env.pi_dir, "extensions", "notes.md"), "# not an extension\n");

        decls = discover_pi_extensions(env.project);
        ids: list[str] = [str(d.id) for d in decls];
        assert "solo" in ids, str(ids);
        assert "bundled" in ids, str(ids);
        assert "packaged" in ids, str(ids);
        assert "notes" not in ids, str(ids);
        for d in decls {
            assert d.runtime == "node", str(d);
            assert d.activation == "sidecar", str(d);
            assert os.path.isfile(d.path), str(d.path);
        }
        assert pi_extension_entry(os.path.join(env.pi_dir, "extensions", "solo.ts")).endswith("solo.ts");
        assert pi_extension_entry(os.path.join(env.pi_dir, "extensions", "notes.md")) == "";
    } finally {
        _leave_env(env);
    }
}

test "project extensions override user extensions with the same id" {
    env = _enter_env();
    try {
        _write(
            os.path.join(env.pi_dir, "extensions", "same.ts"),
            "export default function () {}\n",
        );
        _write(
            os.path.join(env.project, ".pi", "extensions", "same.ts"),
            "export default function () {}\n",
        );
        decls = discover_pi_extensions(env.project);
        matching: list[ExtensionDecl] = [];
        for d in decls {
            if str(d.id) == "same" {
                matching.append(d);
            }
        }
        assert len(matching) == 1, str([str(d.path) for d in matching]);
        assert str(matching[0].path).startswith(env.project), str(matching[0].path);
    } finally {
        _leave_env(env);
    }
}

test "declared extensions come first and keep their own ids" {
    base: list[ExtensionDecl] = [
        ExtensionDecl(id="declared", path="/tmp/declared.mjs", runtime="node", activation="sidecar")
    ];
    extra: list[ExtensionDecl] = [
        ExtensionDecl(id="found", path="/tmp/found.ts", runtime="node", activation="sidecar")
    ];
    merged = merge_extension_decls(base, extra);
    assert [str(d.id) for d in merged] == ["declared", "found"], str(merged);
    winner: list[ExtensionDecl] = [
        ExtensionDecl(id="declared", path="/tmp/other.mjs", runtime="node", activation="sidecar")
    ];
    merged2 = merge_extension_decls(base, winner);
    assert len(merged2) == 1, str(merged2);
    assert str(merged2[0].path) == "/tmp/other.mjs", str(merged2[0].path);
}

test "a .pi/agent extension loads through the node host unmodified" {
    env = _enter_env();
    bridge: any = None;
    try {
        _write(os.path.join(env.pi_dir, "extensions", "ts-greet.ts"), TS_EXTENSION_SOURCE);
        decls = discover_pi_extensions(env.project);
        assert len(decls) == 1, str([str(d.id) for d in decls]);
        decl = decls[0];
        assert str(decl.id) == "ts-greet", str(decl.id);

        reg = default_registry();
        bridge = create_bridge("pi-ext-test");
        ensure_node_host(bridge);
        names: list[str] = load_extension_path(bridge, reg, str(decl.id), str(decl.path), 30.0);
        assert "ts_greet" in names, str(names);
        tool = get_tool(reg, "ts_greet");
        assert tool is not None, "tool not registered";
        out: str = invoke(reg, "ts_greet", {"name": "ada"}, bridge);
        assert "Hi, ada!" in out, out;
    } finally {
        if bridge is not None {
            dispose_bridge(bridge);
        }
        _leave_env(env);
    }
}

test "all_extension_decls merges jackal declarations with pi discovery" {
    env = _enter_env();
    try {
        _write(os.path.join(env.pi_dir, "extensions", "found.ts"), "export default () => {};\n");
        _write(
            os.path.join(env.project, ".jackal", "extensions.json"),
            json.dumps({"extensions": [{"id": "declared", "path": "./declared.mjs"}]}),
        );
        decls = all_extension_decls(env.project);
        ids: list[str] = [str(d.id) for d in decls];
        assert ids == ["declared", "found"], str(ids);

        _write(os.path.join(env.pi_dir, "extensions", "declared.ts"), "export default () => {};\n");
        decls2 = all_extension_decls(env.project);
        for d2 in decls2 {
            if str(d2.id) == "declared" {
                assert str(d2.path) == "./declared.mjs", str(d2.path);
            }
        }
    } finally {
        _leave_env(env);
    }
}

test "project-local declarations are marked for trust gating" {
    env = _enter_env();
    try {
        _write(os.path.join(env.pi_dir, "extensions", "global.ts"), "export default () => {};\n");
        _write(
            os.path.join(env.project, ".pi", "extensions", "local.ts"),
            "export default () => {};\n",
        );
        _write(
            os.path.join(env.project, ".jackal", "extensions.json"),
            json.dumps({"extensions": [{"id": "declared", "path": "./declared.mjs"}]}),
        );
        decls = all_extension_decls(env.project);
        by_id: dict[str, bool] = {};
        for item in decls {
            by_id[str(item.id)] = bool(item.project);
        }
        assert by_id.get("global") is False, str(by_id);
        assert by_id.get("local") is True, str(by_id);
        assert by_id.get("declared") is True, str(by_id);
    } finally {
        _leave_env(env);
    }
}
