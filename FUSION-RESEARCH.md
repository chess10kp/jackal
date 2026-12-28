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

## Offline sensitivity follow-up

The six-policy matrix remains a fixed control, not a target to lower by changing rates or dropping tasks. The benchmark now also prints moderate, heavy and half-price stress. One calibration attempt timed out in Node on the reference provider; the unchanged control passed subsequently. The following probes vary one assumption at a time on `scripts/replay_bench.py`'s `load()` traces, not on live solutions.

- **Test cheap-only first.** Compact 32K costs $3.15 more across seven windows. With one full-price rerun per failure and perfect recovery, it must prevent more than 9.66 percentage points of baseline-cost-weighted reruns versus cheap-only to pay for planning. Conversely, just 4.15 points more reruns for compact than full handoff erase the $1.35 compact advantage. Compute each threshold as the spend gap divided by $32.59. Correlated failures, incomplete recovery and grader misses change the tradeoff.
- Cold-loading each initial cached prefix once (at write rate where applicable) adds $4.97 for lead and $0.99 for cheap-only. This is not a correction to fresh plugin tasks with much smaller inputs.
- At fixed 32K transfer, 500/2K/4K/8K summary outputs cost $9.34/$9.67/$10.11/$10.99. A 16K cap was cheaper in six windows, but cost $0.061 more on persistence because it triggered an otherwise unnecessary summary.
- Leaving one window out at a time, compact savings vs lead span 65.59–75.36%. Removing the four segments sharing one parent conversation gives compact $3.29, full $3.55, independent $8.08, lead $13.64. Neither check corrects for selection of expensive trajectories.
- Holding brief/report at 500/250 and varying duplicate input per delegation from 0 to 2K, 8K and 16K costs $20.32, $20.89, $22.58 and $24.85. Even zero duplicate discovery leaves lead coordination costs.
- Keeping the upgrade and cancellation windows on frontier and using 32K elsewhere costs $20.78 (36.25% below lead). This is a retrospective safety scenario, not a learned routing rule.

Prioritize paired cheap-only vs compact trials with hidden grading and a frontier reference. Log failures by task cost, not just count. A small pilot can identify failure modes but cannot resolve a four-point gap.

## Live subscription pilot — 2026-12-27

50/57 passed across 93 CLI calls. Codex 0.179.0 used ChatGPT login; Claude Code 2.1.358 used Max. Codex weekly usage moved 7% → 8% (zero paid credits); Claude session 13% → 15%, weekly 4% → 5% (usage credits off). These are rounded account snapshots, not isolated charges. No API keys used. The offline dollar estimates above are not measured costs of these runs.

Each standalone got the task and complete numbered pre-fix module. Each pair used a fresh planner (asked for ≤200 words) and a fresh executor given that plan, task and the same complete file. CLI defaults for effort; no tool calls, test feedback or repair turns. Executors returned JSON replacements of inclusive original line ranges. One attempt per cell, shuffled within tasks after a standalone provider screen. Hidden grader ran in network-disabled Node 22 containers. Docker startup timeouts were regraded from saved patches without repeating inference. This tests explicit plan handoff, **not** first-edit Prewalk, 32K compression or Jackal's native tools.

Models: Astra = GPT-6.3 Astra, Sol = GPT-6.2 Sol, Terra = GPT-6.1 Terra, Luna = GPT-6 Luna, Opus and Sonnet = 5.6, Haiku = 5.5. P = pass, S = syntax error, E = empty edit list. Input includes cache reads and writes; seconds sum CLI durations across three tasks, including planning, excluding queueing and grading. Tokenizers and CLI overhead differ.

| Configuration | Provider | Theme | Branch | Input | Cached reads | Output | Seconds |
|---|---|---|---|---:|---:|---:|---:|
| Astra | P | P | P | 87185 | 28032 | 836 | 42 |
| Sol | P | P | P | 93002 | 38016 | 663 | 34 |
| Terra | P | P | P | 89777 | 38400 | 727 | 37 |
| Luna | P | P | S | 87896 | 28800 | 1038 | 32 |
| Opus | P | P | P | 74823 | 4325 | 2922 | 34 |
| Haiku | P | P | P | 76455 | 5363 | 8350 | 43 |
| Sonnet | P | P | P | 75864 | 5011 | 3165 | 31 |
| Astra → Luna | P | S | S | 175695 | 60672 | 2208 | 64 |
| Astra → Haiku | P | P | P | 164789 | 35103 | 9052 | 61 |
| Astra → Terra | P | P | P | 177612 | 70272 | 1771 | 56 |
| Astra → Sonnet | P | P | P | 164142 | 34575 | 3486 | 50 |
| Sol → Luna | S | S | P | 181369 | 74496 | 1818 | 60 |
| Sol → Haiku | P | P | P | 170297 | 82719 | 9667 | 76 |
| Sol → Terra | P | P | P | 183264 | 89472 | 1625 | 60 |
| Sol → Sonnet | P | P | S | 169660 | 44559 | 3283 | 51 |
| Opus → Luna | P | P | E | 163542 | 103413 | 2642 | 41 |
| Opus → Haiku | P | P | P | 152783 | 81684 | 11505 | 63 |
| Opus → Terra | P | P | P | 165469 | 40074 | 3191 | 51 |
| Opus → Sonnet | P | P | P | 152183 | 81156 | 6032 | 51 |

Standalone 20/21, same-family 14/18, cross-family 16/18. Restricting standalone to the four executors gives 11/12 vs paired 30/36. No evidence here for paying for a planner by default. Family comparisons confound model mix and cache order. Luna returned six of seven failing patches; six failures overall were invalid JS (`node --check`), and Opus → Luna returned `[]` on branch. This does not isolate reasoning from patch application. Next test: keep standalone Terra and Haiku as controls, compare anchored edits with line ranges, and allow one syntax-feedback repair before escalating. Include harder tasks; three narrow checks cannot rank models reliably.

## Multi-file subscription pilot

41/57 passed across 93 calls. Same models, auth and one-shot protocol as above, with a file field on each edit. Both stages received complete numbered `host.mjs` and `pi_shim.mjs` sources; the executor also received a fresh plan in paired runs. Shuffled configuration order within each task. No retries or test feedback. Codex weekly usage stayed at 8%, Claude session 16% → 19%, weekly 5% → 5% (rounded snapshots, credits still off or zero).

Three hidden Node 22 process probes drove real JSONL exchanges in network-disabled containers. Hooks and Tree share the parent of `cd868ae`; Prompt starts at `fba5d02^`. For each, the fixed pair passed; the parent and both mixed versions failed. Mixed versions can fail on missing imports. These are narrow integration probes, not full feature or regression coverage.

- Hooks: report all listener, transformer and renderer subscriptions on load, coalesce late additions into one status and clear on unload.
- Tree: fork and navigate via the UI bridge without firing prompt events, refresh retained session manager and command state, reject invalid IDs and propagate rejection.
- Prompt: deliver local start/end events with live and static command context on confirmation and cancellation despite a throwing listener.

P = pass, F = runtime or assertion failure, S = JS syntax error, I = invalid patch format or ranges. Usage columns as above.

| Configuration | Hooks | Tree | Prompt | Input | Cached reads | Output | Seconds |
|---|---|---|---|---:|---:|---:|---:|
| Astra | P | P | P | 98390 | 28032 | 2945 | 70 |
| Sol | P | P | P | 104207 | 38016 | 2552 | 63 |
| Terra | P | P | P | 100982 | 42240 | 2716 | 61 |
| Luna | F | F | I | 99101 | 28800 | 946 | 26 |
| Opus | P | P | P | 91785 | 5514 | 10140 | 85 |
| Haiku | P | P | F | 93417 | 7071 | 36774 | 143 |
| Sonnet | P | P | P | 92826 | 6543 | 13153 | 82 |
| Astra → Luna | S | I | F | 198334 | 60672 | 2895 | 77 |
| Astra → Haiku | P | P | F | 193436 | 35103 | 36897 | 170 |
| Astra → Terra | P | P | P | 200201 | 70272 | 3614 | 87 |
| Astra → Sonnet | P | P | P | 192803 | 34575 | 11030 | 97 |
| Sol → Luna | I | F | F | 204051 | 98560 | 1718 | 54 |
| Sol → Haiku | P | P | F | 199001 | 93215 | 34189 | 161 |
| Sol → Terra | P | P | P | 205938 | 84096 | 3566 | 97 |
| Sol → Sonnet | P | P | P | 198408 | 90127 | 10832 | 92 |
| Opus → Luna | F | S | S | 191781 | 94188 | 7050 | 105 |
| Opus → Haiku | P | P | F | 186895 | 98583 | 41770 | 185 |
| Opus → Terra | P | P | P | 193669 | 77718 | 7040 | 107 |
| Opus → Sonnet | P | P | P | 186273 | 98055 | 14355 | 104 |

Standalone 17/21, same-family 11/18, cross-family 13/18. **Every paired outcome matched that executor alone on the same task** (24 shared passes, 12 shared failures; each standalone reused for three comparisons). The apparent cross-family advantage is entirely explained by executor mix here. Paired input averaged 65,300 tokens versus 32,194 for the four executors alone. No benefit observed from repeating the whole source for planning.

Haiku's four Prompt patches all emitted the literal `"event"` instead of the start/end name. The brief used `{type:event,...}`; test more explicit wording before attributing this to capability. Luna's twelve failures included three malformed patches, three syntax errors and six runtime/assertion failures. Terra and Sonnet each passed 12/12 with and without planners. Test standalone Terra with targeted failure feedback next, rather than mandatory planning. Three related tasks cannot establish a general routing policy.

## Repository trials with native Codex tools

Same three Node extension-host behaviors, fresh complete historical `git archive` trees without Git history, issue briefs instead of source dumps or named files. Agents used workspace-write Codex CLI sessions to search, edit and run Node checks. No builds, API keys or paid credits. Codex weekly usage displayed 9% before and after (rounded, not evidence of zero consumption). Two trials ran concurrently. No product code from these archives was applied to Jackal.

Compared Astra alone with Terra → fresh Terra repair on the same workspace with the failed assertion → Astra only if still failing. Both could iterate on their own tests during a session. Grading used external, network-disabled Node 22 process probes; all parents failed and references passed. All six final workspaces passed regrading and `check_surface.mjs`. These are targeted pass criteria, not proof of complete correctness. Terra implemented Prompt entirely in the shim; Astra's Tree workspace also retained a scratch probe.

| Task | Policy | Hidden grades | Shell commands | Cached input | Uncached input | Output | CLI seconds |
|---|---|---|---:|---:|---:|---:|---:|
| Hooks | Terra | pass | 7 | 184887 | 17793 | 1582 | 46.22 |
| Hooks | Astra | pass | 11 | 337447 | 22004 | 2673 | 83.62 |
| Tree | Terra | fail → pass | 27 | 846304 | 42930 | 5399 | 152.64 |
| Tree | Astra | pass | 11 | 351580 | 23806 | 3581 | 101.11 |
| Prompt | Terra | pass | 7 | 175627 | 16692 | 1473 | 41.25 |
| Prompt | Astra | pass | 16 | 497382 | 27986 | 4413 | 130.18 |

Terra passed 2/3 initially. Tree emitted two unwanted prompt events; the diagnostic led to a successful repair. No escalation occurred, so this does not measure Astra recovery. Astra passed 3/3 initially. Including repair, Terra used 240.11 vs 314.91 summed CLI seconds and 8454 vs 10667 output tokens, but 1284233 vs 1260205 total input tokens. No established dollar or subscription savings. Test in-session repair versus fresh-session rediscovery next; the Tree repair reversed the speed advantage on that task. Results cover one subsystem and are not independent repetitions.

## SWE-bench Lite: matched diagnostic repair

Three [Django test-split issues](https://huggingface.co/datasets/princeton-nlp/SWE-bench_Lite) selected for substantial changes, not a random sample. Used full base-commit source archives, original issue text and workspace-write Codex CLI tools. Graded only `django/` over clean base trees with upstream `test_patch` applied. Ran affected Django modules in network-disabled containers (Python 3.11, SQLite, parallelism 1). This is a local diagnostic experiment, **not a leaderboard score**: agents got hidden failure excerpts after the first pass. All three parents failed, all three gold patches passed. No test edits from agents counted.

- `django__django-11019` media ordering: `forms_tests.tests.test_media`, `admin_inlines.tests`, `admin_widgets.test_autocomplete_widget` (80 tests, 6 skipped). All repairs failed. Remaining failure counts: resumed 8, fresh 3, compact 3, Astra 1. Astra's remaining failure was warning text: expected both conflicting lists, got individual items.
- `django__django-13265` migration ordering for `_order`: `migrations.test_autodetector` (126 tests). All repairs passed.
- `django__django-16820` squashing `index_together` into indexes: `migrations.test_optimizer` and `migrations.test_autodetector` (217 tests). All repairs passed. Some pre-fix assertions conflict with the updated expectations.

Both Terra and Astra initially passed 0/3 despite running repository tests. Each Terra attempt was shared: copy identical failed workspace twice before resuming the original thread. Each arm received up to five failure excerpts (950 characters each). Fresh sessions got the issue again; compact also received changed paths and the previous final report capped together at 1,800 characters, not a model-generated summary. After the initial Astra-only control, gave Astra a matched fresh repair on its own failed patch and diagnostics. No further attempts. 18 CLI invocations, not 24 independent runs.

| Policy including initial work | Passed | Uncached input | Cached input | Output | Shell commands | Summed CLI seconds |
|---|---:|---:|---:|---:|---:|---:|
| Terra resumed | 2/3 | 64368 | 1087892 | 9787 | 42 | 305.29 |
| Terra fresh | 2/3 | 89751 | 995354 | 9472 | 45 | 288.36 |
| Terra compact | 2/3 | 90660 | 1081031 | 9814 | 47 | 299.68 |
| Astra fresh | 2/3 | 80588 | 950659 | 9751 | 43 | 359.80 |

Checked resumed `turn.completed` totals against all three session logs: cumulative, so never add first-turn tokens again. CLI time and command counts are incremental. Weekly Codex usage read 9% → 11%, no credit balance. This is account-level, not per-arm pricing. Resume traded 25,383 fewer uncached tokens for 92,538 additional cached tokens versus fresh. Fresh was fastest in this sample. Compact showed no advantage. Compare with non-oracle diagnostics from agent-authored reproductions before shipping an automatic retry policy.

## SWE-bench Lite: 30 issues without hidden feedback

**Terra alone had the lowest estimated cost per solve. Prewalk had the most passes.** This is a local comparison, not a leaderboard submission. See `scripts/swe30_results.csv` for all 180 policy outcomes. `resume` = Terra self-review, `fix` = Sonnet check then conditional Terra repair, `escalate` = same check then conditional Astra repair. Probe columns are shared task annotations, not evidence supplied to other policies.

Selected 20 Django and 10 SymPy issues from the [Lite test split](https://huggingface.co/datasets/princeton-nlp/SWE-bench_Lite) for varied subsystems and single-module test patches, excluding the prior pilot. Locked the first 30 before inference; every base failed and every reference passed. Used base-commit archives, original issue text, native CLI tools and Python 3.11. Graded production Python changes only on clean trees with the benchmark test patch, running the affected Django or pytest module in a network-disabled container. Identical patches within one issue shared a grade (100 distinct task/patch pairs). Agents never received those test results or reference patches.

| Policy | Django /20 | SymPy /10 | Total /30 | Est. USD | USD/solve | Median seconds | Cache read share |
|---|---:|---:|---:|---:|---:|---:|---:|
| GPT-6.3 Astra | 15 | 6 | 21 | 4.725 | 0.2250 | 39.76 | 91.92% |
| GPT-6.1 Terra | 14 | 7 | 21 | 0.811 | 0.0386 | 38.51 | 93.36% |
| Terra self-review | 13 | 7 | 20 | 1.211 | 0.0606 | 69.15 | 95.19% |
| Sonnet check → Terra | 14 | 7 | 21 | 2.502 | 0.1191 | 48.27 | 90.75% |
| Sonnet check → Astra | 14 | 7 | 21 | 3.201 | 0.1524 | 48.27 | 90.62% |
| Astra → Terra Prewalk | 16 | 7 | 23 | 3.864 | 0.1680 | 53.18 | 90.59% |

Terra’s first patch was shared without the review edits. Self-review always resumed that thread for one challenge-and-repair turn. It lost Django 12747 and rescued nothing. Prewalk asked Astra to explore, plan and make one substantive edit, then gave Terra the resulting patch and up to 4,000 characters of handoff. Every lead produced a patch. Versus Terra alone it gained Django 11630, 13768 and 15738 but lost 12747, about $1.53 per net additional solve. Astra alone gained two and lost two. Four discordant pairs are too few to establish a reliable Prewalk advantage.

Claude Sonnet 5.6 independently wrote one standalone regression script per issue from the unmodified source. Both gated policies triggered when the original failed with an assertion and Terra’s patch still exited 1. Each repair started fresh with Terra’s patch, the issue, probe and failure. Four triggers: Django 13220, 11910 and SymPy 18835, 24066. Only 13220 failed benchmark grading before repair and neither model fixed it. Eight of nine benchmark failures went undetected. No gated repair changed a benchmark verdict. Seven scripts rejected the gold fix in a separate audit, including three triggered scripts. The fourth (24066) passed on gold but failed on a benchmark-passing Terra patch. Benchmark pass is not complete proof of correctness.

Costs charge each policy its full path including failures. [OpenAI standard](https://learn.chatgpt.com/api/docs/pricing) short input/cache read/output USD per million: Terra 1/0.05/5, Astra 8/0.40/40. [Sonnet](https://platform.claude.com/docs/en/about-claude/pricing) 2/0.10/10 plus 2.50 or 4 per million 5-minute or 1-hour cache writes. CSV noncached input includes writes. All 30 resumed counters reconciled as cumulative. Times are CLI durations, adding serial stages and modeling parallel verifier latency as max(implementation, verifier) plus probe and repair time. Excludes hidden grading and queueing. Shared execution took 188 CLI invocations (~$12.29 API-equivalent), not the sum of six hypothetical standalone budgets. Subscription readings: Codex weekly 12% → 16%, Claude session 19% → 26%, weekly 7% → 8%; rounded account-wide counters, no paid credits used.

## Held-out routing and proactive context

**Decision: keep Terra as the cost baseline. Give agents a verified local test command, not a mandatory planning or navigation pass.** Prioritize facts that prevent *observed* failed commands. This is evidence for a harness experiment, not a global change to user settings.

### Trajectory audit

An independent read-only GPT-6.3 Astra audit counted completed shell commands once, excluding `tool_call` wrappers. The earlier 30-task cohort (751 commands), 18-call SWE pilot (117) and seven Jackal sessions (79) yielded 947 commands. Of those, 462 were classified as discovery. That is not a waste estimate: many commands combine reading with search. Only 3 of 259 explicit numeric `sed` ranges in the 30-task cohort were fully covered earlier in uninterrupted discovery. Cross-arm repeats may involve independent agents. The earlier one-shot patches had no tools; Sonnet's 30 final verifier results lack comparable command traces.

The more actionable finding was 54 pytest configuration failures exiting 4 in the 30-task cohort, including 40 standalone invocations. Another ten commands printed the error but exited zero. Half the 54 had already tried `-o addopts=`, which does not remove inherited `PYTEST_ADDOPTS`. A second Astra audit covered all 176 new agent logs (858 commands). It also found missing modules in 16/54 commands mentioning `django.setup(` versus 1/93 mentioning `runtests.py`. These are not matched samples. For Django, supply the interpreter, working directory, import roots and project runner before suggesting standalone reproductions.

**Django setup diagnosis.** All 16 missing-module commands already used the intended interpreter. Ten lost `asgiref`, five could not import `test_sqlite`, and one lacked `psycopg2`. A common mistake was replacing the preconfigured `PYTHONPATH` with `.` or `tests`, dropping the dependency directory. In the harness, prefer `"$PYTHON" -B tests/runtests.py --parallel 1 <label>`. For standalone probes from the checkout root, this initialization succeeded on all 20 Django holdout snapshots with the configured Python 3.11 interpreter and dependency path:

```sh
PYTHONPATH="${PYTHONPATH:+$PYTHONPATH:}tests" DJANGO_SETTINGS_MODULE=test_sqlite \
  "$PYTHON" -B -c 'import django; django.setup(); from django.db import connection; assert connection.vendor == "sqlite"'
```

That checks initialization, not database schema creation, PostgreSQL support or a measured reduction in agent calls. Pass the verified command to each new session rather than unconditionally changing user settings.

### Holdout: 20 Django and four SymPy issues

Selected 24 further issues before candidate runs using the same parent-fails/reference-passes check and hidden affected-module grading. No hidden diagnostics given to agents. The rule frozen after the first 30 chooses Terra for a case-insensitive match of any of: `>>>`, `Traceback`, a triple-backtick fence, the words `assert`, `import` or `def`, or `\bclass \w+\(`. Otherwise it chooses Prewalk. It routed 10/24 to Prewalk. This is a heuristic for explicit example markers, not semantic task difficulty. The route row reuses the selected arm, not another model run.

| Arm | Solved | Commands | Median seconds | Est. total USD |
|---|---:|---:|---:|---:|
| Terra | 21/24 | 120 | 27.99 | 0.458 |
| Terra + check related behavior first | 21/24 | 159 | 34.96 | 0.594 |
| Astra → Terra Prewalk | 21/24 | 163 | 47.14 | 2.867 |
| Selective routing | 20/24 | 147 | 37.63 | 1.446 |
| Terra + location hints | 21/24 | 117 | 28.02 | 0.455 |

Prewalk gained Django 16816 and lost 11848; the selector captured only the loss. The contract prompt asked for analogous implementations, edge cases and a nearby counterexample; it changed no verdict. The navigation packet ranked public Python files by term frequency, rarity, title and path matches from the issue only. It gave three implementation and two test locations with line numbers and short snippets (median 429 characters, rounded). In hindsight these lists intersected the reference implementation paths on 15/24 issues and test paths on 17/24. Definition-oriented searches fell from 25 to 19, but only three shell calls disappeared. Including packet construction, total time rose 8.4%. Do not inject a full repository map on this evidence.

### SymPy: a verified test invocation

The benchmark shell inherited `PYTEST_ADDOPTS=-x --maxfail=1 -n0`, but its isolated Python lacked pytest-xdist. Baseline agents already had the interpreter and runner. The only extra text in the hint arm was:

> Verified environment: prefix every pytest command with PYTEST_ADDOPTS='' (inherited -n0 requires unavailable xdist; -o addopts= alone won't fix this).

| Terra, same 14 issues | Solved | Commands | `-n0` exits 4 | Tasks with test summary | Summed CLI seconds | Est. total USD |
|---|---:|---:|---:|---:|---:|---:|
| Historical baseline | 11 | 98 | 27 | 12 | 627.75 | 0.378 |
| Hint | 11 | 67 | 0 | 14 | 425.60 | 0.261 |
| Environment only | 11 | 68 | 0 | 14 | 463.35 | 0.269 |
| Randomized repeat: baseline | 11 | 96 | 27 | 11 | 664.36 | 0.329 |
| Randomized repeat: hint | 11 | 68 | 0 | 14 | 467.68 | 0.274 |

Ten earlier SymPy tasks plus four from the holdout. The randomized repeat shuffled 28 fresh invocations with seed 9371. Per-task grades were identical across all five arms. Hint vs repeat baseline: commands down 29.2% (12 fewer, two tied, none higher by task), summed time down 29.6%, estimated cost down 16.9%. Test summaries are evidence of execution, not unique coverage. **Prefer the environment-only variant for a controlled sandbox:** it removed only `-n0`, preserving fail-fast. Do not silently clear arbitrary user flags. If the harness does not own the environment, explain the verified incompatibility and scope the workaround to the command.

`scripts/swe_context_results.csv` contains 190 rows: five 24-task comparisons plus five 14-task comparisons. `route` and `sym_base` reuse data. Never sum these as independent trials. `contract`, `nav`, `setup`, `env`, `base2` and `hint2` denote the interventions above in order. `search_commands` uses a broad lexical command match; the narrower definition-search count comes from the separate audit. `test_output` means a pytest pass/fail count or Django `Ran N tests` appeared. `seconds` includes both stages of Prewalk and navigation generation where applicable. Standard short-context prices as above; the 176 new CLI runs cost approximately $5.51 API-equivalent excluding audit work. Codex weekly usage moved from 16% to 22% account-wide, with no credit balance.

## Jackal release: preflight on vs off

The native release ran in a PTY against a loopback chat-completions endpoint.
On SymPy 21847's base tree, 30 fresh processes per arm (shuffled seed 79)
took a median 17.4 ms off vs 19.4 ms on from prompt submission to observing
the first request (p90 18.7 vs 21.2 ms). This excludes process startup and
inference. The provider saw one stable packet through a tool round trip;
none of 98 saved SymPy transcripts contained it. A fresh process recalled
the pytest option error, dropped it after changing flags, then remembered
the successful runner. Separate fixtures exercised nested Jac and Django hints.

For a live decision test, six SymPy polys modules (monomials, constructor,
orderings, dispersion, orthopolys, injections) shared the same missing-xdist
environment above. Shuffled 12 first decisions with seed 831. Each fresh
Codex subscription invocation (GPT-6.1 Terra) got a quiet pytest task, the
installed dependencies and the actual Jackal packet if present (317–319
characters). Asked for one command, no tool access. The loopback endpoint
sent each validated command through Jackal's real `run_command`. Afterward
each failure got one fresh Terra decision with its command and actual error.

| Arm | First commands passing | Passing after ≤1 retry | Shell calls | Summed seconds | API-equivalent USD |
|---|---:|---:|---:|---:|---:|
| Off | 0/6 | 0/6 | 12 | 83.38 | 0.0332 |
| On | 6/6 | 6/6 | 6 | 53.77 | 0.0193 |

All retries tried `-o addopts=` (including quoted empty values), which
does not remove inherited flags. All six preflight commands preserved
`-x --maxfail=1` and ran 33 tests in total. Time sums CLI inference and
submission-to-tool-result intervals, excluding packet capture and startup.
Estimates use the Terra rates above, not subscription charges. Fresh CLI
retries pay CLI context overhead; these are not native multistep model costs.
This isolates one repeated configuration failure, not six independent bugs,
general SWE solve rate, or evidence of savings in healthy environments.

## Preflight on the original 30 SWE-bench Lite issues

60 fresh GPT-6.1 Terra subscription runs, shuffled with seed 9372, three
concurrent. Jackal's release TUI supplied the actual packet (or none) via a
loopback request using the first 2,048 issue characters. Codex CLI received
the full issue, identical interpreter and runner guidance and the packet,
and used its own workspace-write tools. This isolates the packet, not the
Jackal tool loop or cross-session memory. No model saw the grader results.
Graded production Python diffs on fresh base archives with the upstream test
patch in network-disabled Python 3.11 containers. Rechecked red and gold
controls for Django 13220 and SymPy 21847. See `scripts/swe30_preflight.csv`.

| Tasks | Preflight | Passed | Shell calls | Inherited -n0 errors | Summed CLI seconds | Est. USD |
|---|---|---:|---:|---:|---:|---:|
| Django | Off | 12/20 | 81 | 0 | 556.77 | 0.3494 |
| Django | On | 12/20 | 81 | 0 | 589.80 | 0.3364 |
| SymPy | Off | 6/10 | 58 | 19 | 430.98 | 0.2351 |
| SymPy | On | 6/10 | 43 | 0 | 313.56 | 0.1846 |
| All | Off | 18/30 | 139 | 19 | 987.75 | 0.5846 |
| All | On | 18/30 | 124 | 0 | 903.36 | 0.5210 |

Every paired verdict matched. Estimated cost per solve fell from $0.0325
to $0.0289 at the Terra rates above, not subscription charges. Summed
inference/tool time excludes packet capture, grading and queues. Median
task time went from 29.24 to 29.70 seconds. All ten SymPy controls hit
the inherited option failure; none did with the packet. Django showed no
command reduction and took longer. The result supports targeted environment
hints, not a general speedup or an accuracy gain.

## Four policies on the 12 paired failures

Development set, selected after seeing failures, not an unseen evaluation.
All arms used the saved Jackal preflight packet and Codex subscription tools.
Fresh Terra control and contract-discovery implementations, then two separate
branches of each control patch. Shuffled within each stage (seed 4731), three
concurrent. Same clean-tree hidden grader, reusing grades for unchanged patches.
No grader feedback to models. `scripts/swe12_review.csv` records each outcome.

| Policy | Passed | Gained / lost vs control | Commands | Median seconds | Est. USD |
|---|---:|---:|---:|---:|---:|
| Terra control | 3/12 | — | 81 | 32.10 | 0.3064 |
| Terra contract discovery | 2/12 | 0 / 1 | 89 | 37.32 | 0.3444 |
| Independent Terra counterexample + conditional repair | 1/12 | 0 / 2 | 148 | 80.75 | 0.5684 |
| Diff-gated Astra review and repair | 3/12 | 2 / 2 | 154 | 82.34 | 2.5418 |

Control solved Django 11910, 13401 and SymPy 20049. The contract prompt
asked for a caller, analogy, applicable invariants and a boundary check;
it missed 11910. Independent read-only probes triggered Terra repair on
five patches (confirmed verdict plus a nonzero command with error evidence).
The Astra gate matched comparison methods, dependencies, fallback patterns,
large or multifile edits, or observed failing tests. It fired on 10/12,
including intermediate test failures. Astra rescued Django 11630 (model
labels in the warning) and 15202 (missing hostname). Both review paths lost
13401 and 20049: preserving field hashes across model binding conflicted
with the grader's distinct-hash requirement; inferring an implicit origin
suppressed expected velocity errors. An executable assertion does not by
itself establish that the asserted behavior is required.

Full-path costs include shared controls in each policy. Actual execution
was 51 CLI calls, about $3.15 API-equivalent at the earlier rates, not an
invoice. No policy beat the fresh control. The two review branches are
paired to identical starting patches; contract discovery is a separate draw.

## Session benchmark: seven historical development tasks

`scripts/session_tasks.json` links paraphrased work from local OMP and Pi
history to pinned commits. No transcript, identity, or account state is
needed to replay it. These are scoped subsystem snapshots, not whole
checkouts or reconstructions of the original conversation. The two Rune
tasks share code history: use independent sessions, not a shared memory.

| Task | Scope | Baseline failure | Reference |
|---|---|---|---|
| terminal | Jackal app | Shell stream ordering | 18 tools + 14 jobs passed |
| credentials | Jackal app | Pi MCP config inherited | 15 passed |
| claude-stream | Jackal app | Missing transport and stream parser | 43 passed |
| component-lifetime | NeoJac native runtime | Missing cell and lifecycle APIs | 16 passed |
| layout-loop | NeoJac native runtime | Layout feedback and generic state checks | 21 passed |
| seed-version | Jaseci CLI | Missing bootstrap helper | Python checks passed |
| dependency-recovery | Jaseci project | Missing resolver | Python checks passed |

The layout task spans the original bug and the later 0.8.4 compatibility
fix because the intervening version failed a pre-existing list test.
Jaseci checks exercise the Python boundaries only, not compiler integration.
Claude tests are offline, not OAuth or provider availability checks.

Use Python 3.12+ with sibling Git histories named `jackal`, `neojac` and
`jaseci` (or pass `--repos DIR` before the subcommand). Historical branch
objects must be available. Each output must be a new directory outside Git.

```sh
python3 scripts/session_bench.py list
python3 scripts/session_bench.py prepare layout-loop /tmp/task
python3 scripts/session_bench.py baseline layout-loop /tmp/red
python3 scripts/session_bench.py reference layout-loop /tmp/green
python3 scripts/session_bench.py candidate layout-loop /tmp/check --patch solution.diff
```

Expose only the prepared directory to a solver. Give it `TASK.txt` and
collect a production-only Git diff relative to that directory, including
new files. In a separate disposable environment run `python3 -I grade.py`
from each grading tree. Never run untrusted patches on a credentialed
host. The staging tool does not sandbox execution. Use neojac 0.8.4 and
allow frozen Osprey installation for Jackal. Treat setup failures as
infrastructure errors, not failed solves. Count a pass only on successful
exit with `PASS <task>`. Compare policies on identical inputs, counting all
worker and coordinator usage, critical-path time and retries per task.

## Historical task run — 2026-12-28

One randomized pass (seed 723, four concurrent cases) via ChatGPT Codex
subscription, `gpt-6.3-astra` (A) and `gpt-6.1-terra` (T). Each stage
was a fresh Codex CLI turn sharing the edited tree and brief handoff.
No Jackal runtime or preflight injection. Static inspection and Python
checks allowed; native compiler feedback only at grading. Thus this tests
first submissions, not a normal interactive development loop.

| Policy | Solved (of 7) | API-equivalent total | Median solver seconds |
|---|---|---:|---:|
| A | credentials, seed-version | $2.497 | 153 |
| T | none | $0.229 | 67 |
| A first edit → T finishes | terminal | $1.141 | 150 |
| T exploration → A implements | seed-version | $2.679 | 211 |
| A delegates, T implements, A reviews, T repairs if requested (4/7) | seed-version | $2.123 | 160 |
| T triage → chosen implementer (6 A, 1 T) | none | $2.593 | 174 |

Dynamic routing was at turn boundaries; no implementer requested further
escalation. All stages included. Per million fresh/cached/output tokens:
A $8/$0.40/$40, T $1/$0.05/$5. $11.26 total estimate, not a bill.
Raw paired metrics: `/var/tmp/session42.Q5c1/scores.csv` (local only).

25/30 native submissions failed compilation, three failed lifecycle
assertions and two passed. Examples: unused archwire imports after
removing Pi discovery, generic field access and disallowed comments.
The Python dependency recovery task failed in every arm. No routing
policy beat A on count; only prewalk solved terminal. Seven related
tasks with one sample each cannot establish a ranking. Next compare
one compiler-guided repair against static review on identical failed
patches, with reference tests hidden until scoring.
