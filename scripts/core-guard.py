"""Reject legacy or frontend imports reachable from the headless executable."""
import re
from collections import defaultdict
from pathlib import Path

app = Path(__file__).resolve().parents[1] / "app"
deps = defaultdict(set)
for provider, consumer in re.findall(r"([\w.]+)\s*\+\+>\s*([\w.]+)", (app / "archwire.jac").read_text()):
    deps[consumer].add(provider)

forbidden = {
    "agent.session", "agent.session_state", "agent.session_commands",
    "agent.session_config", "agent.session_turn", "agent.session_lifecycle",
    "agent.session_agent_context", "agent.extension_transport",
}
seen = set()
paths = [("cli.launch",)] + [("core." + p.stem,) for p in (app / "core").glob("*.jac")
                              if not p.name.endswith(".test.jac")]
while paths:
    path = paths.pop()
    name = path[-1]
    if name in seen:
        continue
    seen.add(name)
    if name in forbidden or name.startswith(("tui.", "ui.", "agent.plugin_bridge", "osprey.ui.", "plugin_host.")):
        raise SystemExit("forbidden core dependency: " + " -> ".join(path))
    source = app.joinpath(*name.split(".")).with_suffix(".jac")
    for file in (source, source.parent / "impl" / (source.stem + ".impl.jac")):
        if file.exists():
            for dep in re.findall(r"(?m)^\s*import\s+(?:from\s+)?([.\w]+)", file.read_text()):
                if dep.startswith("."):
                    dep = name.rpartition(".")[0] + dep
                deps[name].add(dep)
    paths.extend((*path, dep) for dep in deps[name])
print("core dependencies: ok")
