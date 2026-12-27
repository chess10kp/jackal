# Jackal routing research — 2026-12-27

## Decision and scope

Compare against cheap-only before paying for planning. The cheapest modeled intervention that retains a frontier planner is a compact handoff. No live model has demonstrated equivalent quality. Do not choose a policy on replay cost alone.

Sources: [Cognition's persistent sidekick and compaction routing](https://cognition.com/blog/devin-fusion), [OMP Prewalk](https://github.com/can1357/oh-my-pi/blob/main/docs/prewalk.md), [Copilot Fusion workflow selection](https://docs.github.com/en/copilot/concepts/models/copilot-fusion). These are design references, not Jackal measurements. OMP uses a todo gate and eligible write result; this proxy uses the first successful explicit workspace edit/write, excluding URI messages, not shell mutations. It does not enforce the todo gate.

## Archive evidence

Checkout-only history: 96 OMP sessions, 294 Pi and 25 Codex; no matching Claude Code transcripts. Repeated Pi records were deduplicated and Codex cumulative counters not summed across turns. Free models and subscription pricing mean recorded estimates are not invoices. Among recent OMP calls, cached input was about 47% of recorded spend; Bash and reads supplied about 81% of tool-result text. Seven expensive user-message segments across four session files were selected by long tails after an edit/write, including some non-file writes at window start. They are neither independent nor representative of ordinary prompts.

`scripts/replay_usage.csv` freezes 398 ordered calls, numeric usage, eligibility flags and recorded cost in $0.0000001 units. No prompts, paths or tool bodies. Seven segments: upgrade, integration, permissions, startup, cancellation, login and persistence. Recorded total $32.593109: 66.44M cached tokens ($21.06), 444K new input ($3.55), 401K cache writes ($3.20), 174K generated ($4.78). Rates in dollars per million input/cached/write/output: upgrade 4/0.2/8/20, others 8/0.4/no observed writes/40. Windows inherit the recorded warm prefix. A new task from scratch may have different costs.

## Offline model

At 2K summary tokens, repeated compaction to half the context cap cost $22.93/25.46/29.65/33.75 at 32/64/128/256K versus $32.59 recorded. The smallest cap required 41 summaries. Full Prewalk routed 327 calls. One-shot handoffs at 16/32/64K cost $9.27/9.67/10.44 at 20% relative pricing. The 32K cap includes the summary, retains the recent tail and permits subsequent growth. Synchronized routing cost $26.07, including $8.90 cache rewarming. Independent histories with 81 delegations, 500-token briefs, 250-token reports and 2K duplicate discovery tokens per delegation cost $20.89. Eligible runs are identified retrospectively from read/bash/wait choices; this is not a deployable classifier. No inference latency, cache TTL, semantic context loss or extra child jobs are inferred.

Moderate stress (+25% worker calls, +20% output, 10% failure) put 32K handoff at $14.40 and independent sidekick at $25.24 per equivalent accepted batch. Heavy stress (+50%, +50%, 30%) yielded $23.01 and $33.48. Failures pay for a full frontier rerun with assumed 90% recovery. These are hypothetical probabilities, not grader outcomes. At half-price workers, heavy stress pushed both above baseline.

## Two separate workloads

`bash autoresearch.sh` requires Python 3, Node and local Git history. It runs three historical JavaScript behavior checks on both sides of the fixes, then replays the separate seven-segment usage fixture. No provider calls. Graders target narrow behaviors, not entire commits. Reference and parent should pass and fail respectively. Tasks are Pi provider registration (b80d866), theme enumeration (9ee9848), and session branch traversal (7bd01f9). No Jac compiler required.

`bash autoresearch.sh prepare branch /tmp/new-case` creates a new directory containing only a pre-fix module and task prompt. Use provider or theme for the others. Give only this directory to the candidate, not the repository or graders. Run `bash autoresearch.sh grade branch /tmp/new-case` on trusted output; exit zero means pass. Isolate untrusted candidates and graders in a network-disabled sandbox without credentials. A temporary directory is not isolation. Live orchestration is not part of this offline harness.

## Budget, not a spend authorization

One six-policy sweep of the seven fixed histories (42 policy/segment pairs): lead $32.59, cheap $6.52, full handoff $11.02, 32K $9.67, same-price 32K $27.67, independent $20.89. Total $108.36; three repeats $325.08. Cheap-only scales all baseline charges by 0.2 with the same initial cache availability. Same-price handoff assumes a cold target, not reuse of an identical model's prefix.

Three historical tasks × six policies = 18 live attempts per repeat. Scaling by the mean historical sweep per segment gives $46.44 per repeat or $139.32 for three. Using the smallest/largest observed segment as every task gives $10.47–101.41 per repeat, not confidence bounds or a hard cap. The small plugin tasks may be much shorter and may finish before a handoff. Collect actual usage before expanding. A first screen of lead vs cheap only is $16.76 at the same mean. No paid runs started.

For live comparison randomize policy order within each task, use identical checkpoints and limits, record all retries, tool calls, cache charges, latency and whether transfer actually happened. Divide all spend including failures by accepted solutions; keep unsolved tasks explicit. Review anonymized patches for regressions and hard-coding. Expand beyond plugin tasks into compiler, threading and integration work before judging quality. Three tasks cannot establish non-inferiority. Repeating deterministic replay for hours supplies no additional evidence.
