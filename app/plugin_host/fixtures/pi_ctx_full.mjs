/**
 * Pi-shaped fixture probing the full handler ctx (P-B1): every field and method
 * must report what the Jac side pushed, never a fabricated default.
 *
 * `probe_ctx_full` (tool) and `probe_ctx` (command) return the same JSON so the
 * test can check both entry paths.
 */

function readCtx(ctx) {
  const usage = typeof ctx?.getContextUsage === "function" ? ctx.getContextUsage() : undefined;
  const scoped = ctx?.scopedModels;
  return {
    cwd: typeof ctx?.cwd === "string" ? ctx.cwd : "",
    hasUI: ctx?.hasUI === true,
    mode: typeof ctx?.mode === "string" ? ctx.mode : "",
    model: typeof ctx?.model === "string" ? ctx.model : "",
    thinkingLevel: typeof ctx?.thinkingLevel === "string" ? ctx.thinkingLevel : "",
    scopedModels: Array.isArray(scoped) ? scoped.length : -1,
    isIdle: typeof ctx?.isIdle === "function" ? ctx.isIdle() : null,
    isProjectTrusted:
      typeof ctx?.isProjectTrusted === "function" ? ctx.isProjectTrusted() : null,
    hasPendingMessages:
      typeof ctx?.hasPendingMessages === "function" ? ctx.hasPendingMessages() : null,
    systemPromptLen:
      typeof ctx?.getSystemPrompt === "function" ? ctx.getSystemPrompt().length : -1,
    usageTokens: usage && typeof usage === "object" ? Number(usage.tokens ?? -1) : -1,
    usageWindow: usage && typeof usage === "object" ? Number(usage.contextWindow ?? -1) : -1,
    uiSelect: typeof ctx?.ui?.select,
    uiNotify: typeof ctx?.ui?.notify,
  };
}

export default function activate(api) {
  api.registerTool({
    name: "probe_ctx_full",
    description: "Report the full handler ctx",
    parameters: { type: "object", properties: {} },
    execute: async (_toolCallId, _args, _signal, _onUpdate, ctx) =>
      JSON.stringify(readCtx(ctx)),
  });

  api.registerCommand("ctx-probe", {
    description: "Report the full handler ctx from a command",
    handler: async (_args, ctx) => JSON.stringify(readCtx(ctx)),
  });

  api.on("session_start", async (event, ctx) => {
    api.appendEntry("ctx_probe", {
      where: "session_start",
      cwd: ctx?.cwd ?? "",
      mode: ctx?.mode ?? "",
      trusted: typeof ctx?.isProjectTrusted === "function" ? ctx.isProjectTrusted() : null,
      event_reason: event?.reason ?? "",
    });
  });
}
