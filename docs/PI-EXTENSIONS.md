# Pi extensions

Jackal runs Pi extensions as they are: a `.ts` or `.js` file that default-exports
`function (pi) { … }` goes into an extensions directory and its tools, commands,
hooks, and UI calls work in the TUI and the CLI.

```bash
mkdir -p ~/.pi/agent/extensions/hello
cat > ~/.pi/agent/extensions/hello/index.ts <<'EOF'
export default function (pi) {
  pi.registerTool({
    name: "hello",
    label: "Hello",
    description: "Say hello",
    parameters: { type: "object", properties: { name: { type: "string" } }, required: [] },
    async execute(_id, params) {
      return { content: [{ type: "text", text: `Hello, ${params?.name ?? "world"}!` }] };
    },
  });
}
EOF
./bin/jackal-tui          # /help lists the tool; ask the model to use it
```

The TUI reports the load as `ext extensions: ready 1/1`, the tool appears as a
`● hello` row, and its result as `↳ Hello, ada!`.

## Where extensions are discovered

`agent/pi_extensions.jac` scans, in this order (later roots override earlier
ones with the same id):

| Order | Directory |
|-------|-----------|
| 1 | `$JACKAL_AGENT_DIR/extensions` |
| 2 | `$PI_CODING_AGENT_DIR/extensions` (default `~/.pi/agent/extensions`) |
| 3 | `~/.jackal/extensions` |
| 4 | `<cwd>/.pi/extensions` and `<cwd>/.jackal/extensions`, nearest first through the ancestors |

Each entry in those directories is resolved in this order:

1. a file with an extension suffix (`.ts`, `.mts`, `.js`, `.mjs`, `.cjs`),
2. a directory with `package.json` — its `main` (then a string `exports`) is used,
3. a directory with `index.{ts,mts,js,mjs,cjs}` (then `extension.*`).

Anything else (`.md`, dotfiles) is ignored. The extension id is the entry name
with the suffix and a trailing `/index` stripped, non-alphanumerics folded to
`-`; `hello/index.ts` is `hello`, `solo.ts` is `solo`.

## Precedence and declarations

`<repo>/.jackal/extensions.json` (or `.jackal` as a JSON file with an
`extensions` key) still works and is read first:

```json
{ "extensions": [{ "id": "hello", "path": "./extensions/hello.ts" }] }
```

`all_extension_decls()` merges both sources: a declared entry beats a discovered
one with the same id, and a project extension beats a user extension. The
session boot loads the merged list (`session_lifecycle`), so discovery needs no
configuration at all.

## How a discovered extension is loaded

Discovered entries become ordinary `ExtensionDecl`s (`runtime="node"`,
`activation="sidecar"`), so they travel the same path as a declared extension:
the Node sidecar (`app/plugin_host/`) imports the module with ESM `import()`
and calls its default export with the `pi` API. Consequences worth knowing:

- `package.json` dependencies resolve normally, because the module is imported
  from its own directory.
- TypeScript works through Node's type stripping (Node ≥ 22.18); nothing is
  compiled or bundled. A file that needs a real transform step must ship the
  built `.js` and point `main` at it.
- Relative imports inside a package resolve against the extension file, so the
  usual `src/` + `dist/` layouts work when `main` names the built entry.
- A module that throws while activating is reported per extension (`ext_load`
  error), and the rest still load.

## What is left

`docs/EXTENSION-SURFACE-PLAN.md` tracks the API surface itself (events, `ctx`,
`ctx.ui`, renderers, registries, trust). Discovery and loading — including pi
packages that ship an extension directory — are covered here; the
compatibility tier reported by the host (`host_hello.caps`) is what decides
which of those surfaces an extension may rely on.

## Tests

```bash
cd app
neojac test agent/pi_extensions.jac   # roots, entry resolution, override order,
                                      # and a real .ts extension loaded through the
                                      # node host with its tool invoked
neojac test agent/plugin_bridge.jac   # the sidecar protocol itself
```

## Measuring the surface against real Pi extensions

```bash
node app/plugin_host/probe_examples.mjs            # the installed Pi package's examples
node app/plugin_host/probe_examples.mjs ./my-exts  # any directory of extensions
```

It spawns the real host, sends one `ext_load` per candidate, and prints how many
loaded (plus registered tool/command counts) and the failure reasons. It exits 0
— it is a report, not a gate; `agent/pi_compat.test.jac` is the gate.

Last run against Pi 1.6.1's `examples/extensions` (78 candidates): **73 load**,
with 29 tools and 54 commands registered. The five that do not load are two
`oauth` providers (declared unsupported, fail loud), `gondolin` (needs a package
we do not install), `hello` (re-exports a type as a value — see below), and
`jev-router` (`pi.registerVirtualModel`, declared unsupported).

Loading is not the same as working: a fixture that loads can still hit an
unsupported call at run time, which fails loud with a capability error rather
than returning a fake value.

### Two loading caveats

- **Types are stripped, not compiled.** Node 22 imports `.ts` directly, but only
  for erasable syntax: `enum`, `namespace`, parameter properties, and
  value-space re-exports of types (`export { Type } from "…"`) fail. Extensions
  written for Pi's compiler should use `import type` / `export type`.
- **Extensions must live outside `node_modules`.** Node refuses to strip types
  for files under `node_modules`, so an installed package's TypeScript entry has
  to be staged to a cache directory before import (Pi does this too, under
  `~/.pi/agent/tmp/extensions/`). Our package support (P-F1) has to do the same.
