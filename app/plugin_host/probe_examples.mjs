#!/usr/bin/env node
/**
 * Load real Pi example extensions through this host and report what happens.
 *
 *   node app/plugin_host/probe_examples.mjs [/path/to/pi/examples/extensions]
 *
 * Default dir: the installed pi-coding-agent package's examples/extensions.
 * For each candidate (a *.ts/*.mts/*.js/*.mjs file, or a directory with an
 * entry point) we send one ext_load and record: loaded, error message, tool and
 * command counts. No driver, no session — this measures the extension surface,
 * not an agent run.
 *
 * Exit code is always 0: this is a report, not a gate.
 */

import { spawn } from "node:child_process";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, statSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const hostPath = join(here, "host.mjs");

const DEFAULT_EXAMPLES = "/opt/npm/lib/node_modules/@earendil-works/pi-coding-agent/examples/extensions";
const sourceDir = resolve(process.argv[2] ?? DEFAULT_EXAMPLES);

// Node refuses to strip types for files under node_modules, so an installed
// Pi package's .ts examples can only be imported after staging them elsewhere.
// Link the package's node_modules so bare specifiers (@mariozechner/pi-tui)
// still resolve the way they do in place.
function stage(source) {
  if (!source.includes("node_modules")) {
    return source;
  }
  let pkgRoot = source;
  while (pkgRoot !== dirname(pkgRoot)) {
    pkgRoot = dirname(pkgRoot);
    if (existsSync(join(pkgRoot, "package.json")) && existsSync(join(pkgRoot, "node_modules"))) {
      break;
    }
  }
  const staged = mkdtempSync(join(tmpdir(), "pi-examples-"));
  cpSync(source, staged, { recursive: true });
  const mods = join(pkgRoot, "node_modules");
  if (existsSync(mods)) {
    // Mirror the package's dependencies instead of linking the directory, so
    // the package can also import itself (`@earendil-works/pi-coding-agent`),
    // which examples do for defineTool/serializeConversation.
    const target = join(staged, "node_modules");
    mkdirSync(target, { recursive: true });
    for (const name of readdirSync(mods)) {
      if (name.startsWith("@")) {
        const scope = join(target, name);
        mkdirSync(scope, { recursive: true });
        for (const inner of readdirSync(join(mods, name))) {
          try {
            symlinkSync(join(mods, name, inner), join(scope, inner), "dir");
          } catch {
            /* best effort */
          }
        }
      } else {
        try {
          symlinkSync(join(mods, name), join(target, name), "dir");
        } catch {
          /* best effort */
        }
      }
    }
    const selfScope = join(target, "@earendil-works");
    mkdirSync(selfScope, { recursive: true });
    try {
      symlinkSync(pkgRoot, join(selfScope, "pi-coding-agent"), "dir");
    } catch {
      /* best effort */
    }
  }
  process.stderr.write(`staged ${source} -> ${staged}\n`);
  return staged;
}

const targetDir = stage(sourceDir);
const PER_FILE_MS = 20000;

const ENTRY_NAMES = [
  "index.ts",
  "index.mts",
  "index.js",
  "index.mjs",
  "index.cjs",
  "extension.ts",
  "extension.mts",
  "extension.js",
  "extension.mjs",
];
const FILE_SUFFIXES = [".ts", ".mts", ".js", ".mjs", ".cjs"];

function candidates(dir) {
  const out = [];
  for (const name of readdirSync(dir).sort()) {
    if (name.startsWith(".")) {
      continue;
    }
    const full = join(dir, name);
    const st = statSync(full);
    if (st.isFile() && FILE_SUFFIXES.some((s) => name.endsWith(s)) && !name.endsWith(".d.ts")) {
      out.push({ id: name.replace(/\.(m|c)?ts$|\.(m|c)?js$/, ""), path: full });
    } else if (st.isDirectory()) {
      for (const entryName of ENTRY_NAMES) {
        const entry = join(full, entryName);
        try {
          if (statSync(entry).isFile()) {
            out.push({ id: name, path: entry });
            break;
          }
        } catch {
          /* keep looking */
        }
      }
    }
  }
  return out;
}

const ctxStatic = {
  cwd: process.cwd(),
  has_ui: false,
  mode: "print",
  project_trusted: true,
  system_prompt: "probe",
};
const ctxLive = {
  model: "mock",
  thinking_level: "off",
  scoped_models: [],
  is_idle: true,
  has_pending_messages: false,
  context_usage: { tokens: 0, contextWindow: 128000, percent: 0 },
};

const child = spawn(process.execPath, [hostPath], {
  stdio: ["pipe", "pipe", "inherit"],
});
child.stdout.setEncoding("utf8");

let buffer = "";
const waiters = new Map();
child.stdout.on("data", (chunk) => {
  buffer += chunk;
  let idx = buffer.indexOf("\n");
  while (idx >= 0) {
    const line = buffer.slice(0, idx).trim();
    buffer = buffer.slice(idx + 1);
    idx = buffer.indexOf("\n");
    if (!line) {
      continue;
    }
    let env;
    try {
      env = JSON.parse(line);
    } catch {
      continue;
    }
    const key = env.correlation_id || "";
    const waiter = waiters.get(key);
    if (waiter) {
      waiters.delete(key);
      waiter(env);
    }
  }
});

let counter = 0;
function request(kind, payload) {
  const corr = `probe-${++counter}`;
  return new Promise((res) => {
    const timer = setTimeout(() => {
      waiters.delete(corr);
      res({ payload: { error: `timeout after ${PER_FILE_MS}ms` } });
    }, PER_FILE_MS);
    waiters.set(corr, (env) => {
      clearTimeout(timer);
      res(env);
    });
    child.stdin.write(
      JSON.stringify({
        version: 1,
        session_id: "probe",
        correlation_id: corr,
        kind,
        payload,
      }) + "\n",
    );
  });
}

const files = candidates(targetDir);
const rows = [];

for (const file of files) {
  const reply = await request("ext_load", {
    id: file.id,
    path: file.path,
    has_ui: false,
    ctx: ctxStatic,
    ctx_live: ctxLive,
  });
  const p = reply.payload ?? {};
  rows.push({
    id: file.id,
    ok: !p.error,
    error: p.error ?? "",
    tools: (p.tools ?? []).length,
    commands: (p.commands ?? []).length,
    hooks: 0,
  });
  // ext_unload has no reply; drop the extension without waiting for one.
  child.stdin.write(
    JSON.stringify({
      version: 1,
      session_id: "probe",
      correlation_id: `unload-${counter}`,
      kind: "ext_unload",
      payload: { id: file.id },
    }) + "\n",
  );
  process.stderr.write(`  ${rows.length}/${files.length} ${file.id}\n`);
}

const failed = rows.filter((r) => !r.ok);
const ok = rows.filter((r) => r.ok);

process.stdout.write(`\n${targetDir}\n`);
process.stdout.write(
  `${rows.length} candidates, ${ok.length} loaded, ${failed.length} failed\n`,
);
process.stdout.write(
  `tools registered ${ok.reduce((n, r) => n + r.tools, 0)}, ` +
    `commands ${ok.reduce((n, r) => n + r.commands, 0)}\n\n`,
);
if (failed.length) {
  const buckets = new Map();
  for (const r of failed) {
    const key = r.error.replace(/^[^(]*\(([^)]*)\):?\s*/, "").slice(0, 90);
    buckets.set(key, [...(buckets.get(key) ?? []), r.id]);
  }
  process.stdout.write("failures by reason:\n");
  for (const [reason, ids] of [...buckets.entries()].sort((a, b) => b[1].length - a[1].length)) {
    process.stdout.write(`  ${ids.length}\t${reason}\n\t${ids.join(", ")}\n`);
  }
  process.stdout.write("\n");
}
if (ok.length) {
  process.stdout.write("loaded: " + ok.map((r) => r.id).join(", ") + "\n");
}

child.stdin.end();
child.kill();
