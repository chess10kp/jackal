import json;
import os;
import shutil;
import subprocess;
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
import from .extension_packages { package_command, installed_package_decls }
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

test "installed Pi packages survive discovery and update atomically" {
    env = _enter_env();
    try {
        source: str = os.path.join(env.project, "local package");
        manifest: str = os.path.join(source, "package.json");
        _write(manifest, json.dumps({
            "name": "@example/dual",
            "version": "1.0.0",
            "pi": {"extensions": ["./first.ts", "./second"]},
            "scripts": {"postinstall": "exit 1"}
        }));
        _write(os.path.join(source, "first.ts"), TS_EXTENSION_SOURCE);
        _write(os.path.join(source, "second", "index.mjs"), "export default () => {};");
        result: str = package_command(env.project, "/package install 'local package'");
        assert "Installed @example/dual" in result, result;
        assert "1.0.0" in package_command(env.project, "/package list");
        found = installed_package_decls();
        assert len(found) == 2;
        assert found[0].id == "@example/dual" and not found[0].project;
        assert found[1].path.endswith("second/index.mjs");
        old_path: str = found[0].path;
        assert old_path.startswith(env.jackal_dir);
        assert "Disabled" in package_command(env.project, "/package disable @example/dual");
        assert "[disabled]" in package_command(env.project, "/package list");
        assert not installed_package_decls();
        assert old_path not in [str(d.path) for d in all_extension_decls(env.project)];
        assert os.path.isfile(old_path);
        assert "Enabled" in package_command(env.project, "/package enable @example/dual");
        assert "[enabled]" in package_command(env.project, "/package list");
        os.unlink(os.path.join(source, "first.ts"));
        assert "error" in package_command(env.project, "/package update @example/dual");
        assert old_path in [str(d.path) for d in all_extension_decls(env.project)];
        _write(manifest, json.dumps({"name": "@example/dual", "main": "second/index.mjs"}));
        assert "Updated" in package_command(env.project, "/package update");
        assert not os.path.exists(old_path);
        assert installed_package_decls()[0].path.endswith("second/index.mjs");
        assert "Removed" in package_command(env.project, "/package remove @example/dual");
        assert not installed_package_decls();
        assert os.path.isfile(manifest);
    } finally {
        _leave_env(env);
    }
}

test "package commands reject escaping paths and npm options" {
    env = _enter_env();
    try {
        _write(os.path.join(env.project, "bad", "package.json"), json.dumps({"main": "../outside.js"}));
        _write(os.path.join(env.project, "outside.js"), "export default () => {};");
        assert "error" in package_command(env.project, "/package install bad");
        os.symlink(os.path.join(env.project, "outside.js"), os.path.join(env.project, "bad", "index.js"));
        assert "symlink" in package_command(env.project, "/package install bad");
        assert "Invalid npm" in package_command(env.project, "/package install npm:--global");
        assert "Invalid npm" in package_command(env.project, "/package install npm:@scope/../outside");
        for bad in ["--upload-pack=cmd", "ext::cmd", "http://host/repo", "https://user:pass@host/repo", "/tmp#--help", "/tmp#main:other", "/tmp#../bad", "/tmp#"] {
            assert "Invalid Git" in package_command(env.project, "/package install git:" + bad), bad;
        }
        assert "not installed" in package_command(env.project, "/package remove ../project");
        assert os.path.isfile(os.path.join(env.project, "outside.js"));
        assert not os.listdir(os.path.join(env.jackal_dir, "packages"));
    } finally {
        _leave_env(env);
    }
}

def _fixture_git(folder: str, args: list[str]) {
    subprocess.run(
        ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.org",
         "-c", "core.hooksPath=" + os.devnull, "-c", "commit.gpgSign=false"] + args,
        cwd=folder, check=True, capture_output=True
    );
}

test "Git packages track the selected branch and stay disabled across updates" {
    env = _enter_env();
    try {
        repo: str = os.path.join(env.project, "fixture");
        script: str = os.path.join(repo, "index.js");
        _write(script, "export default 1;");
        _fixture_git(repo, ["init", "-b", "stable"]);
        _fixture_git(repo, ["add", "index.js"]);
        _fixture_git(repo, ["commit", "-m", "first"]);
        _fixture_git(repo, ["checkout", "-b", "other"]);
        _write(script, "export default 2;");
        _fixture_git(repo, ["commit", "-am", "other"]);
        result: str = package_command(env.project, "/package install 'git:file://" + repo + "#stable'");
        assert "Installed fixture" in result, result;
        installed: str = installed_package_decls()[0].path;
        with open(installed) as fh {
            assert fh.read() == "export default 1;";
        }
        assert not os.path.exists(os.path.join(os.path.dirname(installed), ".git"));
        _fixture_git(repo, ["checkout", "stable"]);
        _write(script, "export default 3;");
        _fixture_git(repo, ["commit", "-am", "new"]);
        assert "Disabled" in package_command(env.project, "/package disable fixture");
        assert "Updated" in package_command(env.project, "/package update fixture");
        assert not installed_package_decls();
        assert "Enabled" in package_command(env.project, "/package enable fixture");
        with open(installed_package_decls()[0].path) as updated {
            assert updated.read() == "export default 3;";
        }
    } finally {
        _leave_env(env);
    }
}
