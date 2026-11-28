/**
 * Resources fixture: contributes a skill path, a prompt path and a theme path
 * through Pi's `resources_discover` result shape.
 *
 * The skill path is resolved relative to the event cwd, matching Pi's
 * resolveResourcePath behaviour.
 */

export default function activate(pi) {
  pi.on("resources_discover", async (event) => {
    const cwd = String(event?.cwd ?? "");
    return {
      skillPaths: [cwd + "/from-extension-skill"],
      promptPaths: [cwd + "/from-extension-prompts"],
      themePaths: [cwd + "/from-extension-theme.json"],
    };
  });
}
