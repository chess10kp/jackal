#!/usr/bin/env node
/**
 * Check this host's extension surface against the pinned Pi manifest.
 *
 *   node app/plugin_host/check_surface.mjs
 *
 * Every name Pi documents must be either real on our objects or declared in
 * UNSUPPORTED_SURFACE with a reason. Silent gaps are the failure mode this
 * guards: a Pi bump that adds a method fails here before it fails in a test
 * suite nobody ran.
 *
 * Exit 1 with a diff on any missing name; extra names are reported but do not
 * fail (we may offer helpers Pi does not).
 */

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { describeSurface, PI_COMPAT_VERSION, UNSUPPORTED_SURFACE } from "./pi_shim.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const manifestPath = join(here, "pi_surface.json");

function fail(msg) {
  process.stderr.write(msg + "\n");
  process.exit(1);
}

let manifest;
try {
  manifest = JSON.parse(readFileSync(manifestPath, "utf-8"));
} catch (err) {
  fail(`cannot read ${manifestPath}: ${err instanceof Error ? err.message : String(err)}`);
}

const surface = describeSurface();

if (String(manifest.pi_version) !== PI_COMPAT_VERSION) {
  fail(
    `pinned manifest is Pi ${manifest.pi_version} but the shim claims ${PI_COMPAT_VERSION}; ` +
      `regenerate with scripts/pi-surface.py and bump PI_COMPAT_VERSION (or restore the old pin)`,
  );
}

const groups = ["api", "ctx", "command_ctx", "tool_ctx", "ui"];
const problems = [];
const extras = [];

for (const group of groups) {
  const expected = manifest[group] ?? [];
  const have = new Set(surface[group] ?? []);
  const declared = new Set(Object.keys(UNSUPPORTED_SURFACE[group] ?? {}));
  const missing = expected.filter((name) => !have.has(name) && !declared.has(name));
  if (missing.length) {
    problems.push(`${group}: ${missing.join(", ")}`);
  }
  // command/tool ctx extend the base ctx, so base names are legitimately there.
  const allowed = new Set(expected);
  if (group === "command_ctx" || group === "tool_ctx") {
    for (const name of manifest.ctx ?? []) {
      allowed.add(name);
    }
  }
  const extraNames = [...have].filter((name) => !allowed.has(name));
  if (extraNames.length) {
    extras.push(`${group}: ${extraNames.join(", ")}`);
  }
}

if (extras.length) {
  process.stderr.write(
    "surface names we offer that Pi does not document (informational):\n  " +
      extras.join("\n  ") +
      "\n",
  );
}

if (problems.length) {
  fail(
    "extension surface gaps against Pi " +
      manifest.pi_version +
      ":\n  " +
      problems.join("\n  ") +
      "\n\nImplement them, or list them in UNSUPPORTED_SURFACE with a reason.",
  );
}

process.stdout.write(
  `surface ok: Pi ${manifest.pi_version}, ` +
    groups.map((g) => `${g} ${(manifest[g] ?? []).length}`).join(" / ") +
    `, ${Object.keys(UNSUPPORTED_SURFACE.ui).length} ui names declared unsupported\n`,
);
