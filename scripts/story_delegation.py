"""Story: two background subagents run concurrently and return independent results."""

import json
import secrets

AGENTS = ".jackal/sessions/agents/sess_123"

# Each child calls this; it only opens once both children are inside it at the same time.
GATE = """#!/bin/sh
mkdir -p .gate
me=.gate/$$
date +%s%N > "$me.start"
n=0
while [ "$(ls .gate | grep -c '\\.start$')" -lt 2 ]; do
  n=$((n + 1))
  if [ "$n" -gt 300 ]; then echo "gate timeout: no concurrent peer"; exit 1; fi
  sleep 0.1
done
date +%s%N > "$me.end"
echo "gate open"
"""

# Parent blocks on this until both child agent records report completion.
WAIT = f"""#!/bin/sh
n=0
while [ "$(grep -lE '"status":[[:space:]]*"done"' {AGENTS}/*.json 2>/dev/null | wc -l)" -lt 2 ]; do
  n=$((n + 1))
  if [ "$n" -gt 100 ]; then echo "children did not finish"; exit 1; fi
  sleep 0.1
done
echo "children finished"
"""


def _task(name: str) -> str:
    return (f"Run the shell command `sh gate.sh` from the project root. After it prints 'gate open', "
            f"read {name}.txt and reply with exactly its contents and nothing else.")


def _records(s) -> list:
    folder = s.root / AGENTS
    assert folder.is_dir(), f"no subagent records were persisted under {AGENTS}"
    out = [json.loads(p.read_text()) for p in sorted(folder.glob("*.json"))]
    assert len(out) == 2, f"expected exactly two subagent jobs, found {[r.get('label') for r in out]}"
    return out


def delegation(s) -> None:
    tokens = {name: f"{name}-{secrets.token_hex(6)}" for name in ("alpha", "bravo")}
    for name, token in tokens.items():
        s.write(f"{name}.txt", token + "\n")
    s.write("gate.sh", GATE)
    s.write("wait_children.sh", WAIT)
    s.write(".gitignore", ".gate/\n.jackal/\n")
    s.seed()

    if s.live:
        answer = s.run(
            "Start two background subagents in parallel (background=true), one per task below, passing each "
            "task verbatim. Then wait for both jobs to finish and report each job's answer, labelled by its "
            "file name.\nTask 1: " + _task("alpha") + "\nTask 2: " + _task("bravo"),
            [],
        )
        for token in tokens.values():
            assert token in answer, f"parent answer lacks child result {token}: {answer!r}"
    else:
        spawn = [{"name": "subagent", "args": {"task": _task(name), "background": True}} for name in tokens]
        wait = {"name": "run_command", "args": {"cmd": "sh wait_children.sh", "timeout_secs": 90}}
        gate = {"tool_calls": [{"name": "run_command", "args": {"cmd": "sh gate.sh", "timeout_secs": 60}}]}
        # The parent blocks in wait_children.sh during its first turn, so only the two children
        # consume the gate steps; afterwards the exhausted script makes each child echo its own task.
        s.run("Delegate the alpha and bravo lookups to background subagents and collect both results.", [
            {"tool_calls": spawn + [wait]},
            gate,
            gate,
        ])
        gate_results = [c["last"]["content"] for c in s.calls if c["last"]["role"] == "tool"
                        and "gate" in c["last"]["content"]]
        assert sum("gate open" in r for r in gate_results) == 2, f"both children must pass the gate: {gate_results}"
        assert any("children finished" in c["last"]["content"] for c in s.calls), \
            "parent never observed both children completing"
        # A later parent turn collects each result by job id from the persisted agent records.
        ids = [r["id"] for r in _records(s)]
        before = len(s.calls)
        s.run("Collect the delegated job results.", [
            {"tool_calls": [{"name": "job", "args": {"action": "status", "job_id": i}}]} for i in ids
        ] + [{"text": "collected"}])
        views = {}
        for call in s.calls[before:]:
            content = call["last"]["content"]
            for i in ids:
                if f'"id": "{i}"' in content:
                    views[i] = json.loads(content[content.index("{"):content.rindex("}") + 1])
        assert set(views) == set(ids), f"parent could not read both job results: {list(views)}"
        assert all(v.get("status") == "done" and v.get("result") for v in views.values()), views

    records = _records(s)
    seen = set()
    for record in records:
        assert record.get("status") == "done", f"{record.get('label')} ended {record.get('status')}: " \
            f"{record.get('error')}"
        task = str(record["messages"][0]["content"])
        own = next(name for name in tokens if f"{name}.txt" in task)
        other = next(name for name in tokens if name != own)
        assert f"{other}.txt" not in task, f"child task mixes both assignments: {task!r}"
        result = str(record.get("result", ""))
        expected = tokens[own] if s.live else f"{own}.txt"
        assert expected in result, f"{own} child result lacks its own answer {expected!r}: {result!r}"
        assert tokens[other] not in result and f"{other}.txt" not in result, \
            f"{own} child result leaked the {other} job: {result!r}"
        seen.add(own)
    assert seen == set(tokens), f"each task must run in its own subagent, got {seen}"

    gate = s.root / ".gate"
    starts = sorted(int(p.read_text()) for p in gate.glob("*.start"))
    ends = sorted(int(p.read_text()) for p in gate.glob("*.end"))
    assert len(starts) == 2 and len(ends) == 2, f"each child must enter and leave the gate once: {starts} {ends}"
    assert max(starts) < min(ends), "children never overlapped; they ran sequentially"
