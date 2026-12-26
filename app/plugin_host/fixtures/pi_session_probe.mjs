/**
 * Session fixture: reports ctx.sessionManager so the test can check the entry
 * tree the Jac side pushed (ids, branch, context projection) instead of
 * whatever a stub would invent.
 */

function readSession(ctx) {
  const sm = ctx?.sessionManager;
  if (!sm || typeof sm.getEntries !== "function") {
    return { missing: true };
  }
  const entries = sm.getEntries();
  const branch = sm.getBranch();
  const projection = sm.buildSessionProjection();
  const leafId = sm.getLeafId();
  const leaf = sm.getLeafEntry();
  const last = entries.length ? entries[entries.length - 1] : null;
  return {
    missing: false,
    sessionId: sm.getSessionId(),
    sessionFile: sm.getSessionFile() ?? "",
    sessionDir: sm.getSessionDir(),
    cwd: sm.getCwd(),
    name: sm.getSessionName() ?? "",
    headerVersion: sm.getHeader()?.version ?? 0,
    entries: entries.length,
    branch: branch.length,
    contextEntries: sm.buildContextEntries().length,
    contextMessages: projection.messages.length,
    leafId,
    leafIsLast: last ? leafId === last.id : leafId === "",
    leafMessageRole: leaf?.message?.role ?? "",
    firstEntryId: entries.length ? entries[0].id : "",
    firstParentNull: entries.length ? entries[0].parentId === null : false,
    treeRoots: sm.getTree().roots.length,
    labels: Object.keys(
      entries.reduce((acc, row) => {
        const label = sm.getLabel(row.id);
        if (label) {
          acc[label] = true;
        }
        return acc;
      }, {}),
    ).sort(),
    unknownEntry: sm.getEntry("does-not-exist"),
  };
}

export default function activate(api) {
  api.registerTool({
    name: "probe_session",
    description: "Report ctx.sessionManager state",
    parameters: { type: "object", properties: {} },
    execute: async (_toolCallId, _args, _signal, _onUpdate, ctx) =>
      JSON.stringify(readSession(ctx)),
  });

  api.registerCommand("session-probe", {
    description: "Report ctx.sessionManager state from a command",
    handler: async (_args, ctx) => JSON.stringify(readSession(ctx)),
  });
  api.registerCommand("tree-probe", {
    description: "Navigate and fork using one live command context",
    async handler(args, ctx) {
      if (args) return ctx.navigateTree(args);
      const sm = ctx.sessionManager;
      const [user, assistant] = sm.getEntries().filter((row) => row.type === "message");
      const moved = await ctx.navigateTree(user.id);
      const atStart = sm.buildSessionProjection().messages.length;
      const forked = await ctx.fork(assistant.id);
      api.on("session_shutdown", () => ctx.ui.notify(sm.getSessionId()));
      return JSON.stringify({ moved, atStart, forked, session: readSession(ctx) });
    },
  });
}
