# Jackal context experiments

Keep research in this repository. `scripts/context_experiments.py` compares paired observations; `app/` owns production policies. No experimental policy is enabled by running an analysis. [Original pilots](CONTEXT-RESEARCH.md) provide hypotheses, not independent validation.

## Phase 0: research design

**Proposed for review, not a run authorization.** Can Jackal reduce cost per
independently verified repair without materially reducing correctness, holding
the model fixed? First establish whether we can measure what happens when
Jackal removes **one observation**. No ranking method or memory store is assumed.

In [E02](#e02-pilot--2026-12-31), the same `layout-loop` evidence returned
on the first call in all six highest-ranked evictions **and all six full-context
controls**. A return is not evidence of forgetting. [E02b](#e02b-pilot--2026-12-31)
changed access *after* eviction, not whether to evict. Its apparent repair
advantage did not survive the [order check](#post-hoc-check-reverse-execution-order).
Both pilots, the seven historical tasks and the transcript examples used
to develop these ideas are development evidence only.

### Questions and decisions

| Question | Change just this | What the answer decides |
|---|---|---|
| Importance | Keep one sampled observation vs remove its body once | How much does retaining it change verified success with ordinary tools available? |
| Prediction | Remove the model's lowest-ranked observation vs the oldest eligible one, freeing the same tokens | Does asking the agent beat recency? Compare frequency, static references and history separately. |
| Eviction | Run the selected policy vs stock Jackal throughout a task at the same context limit | Does the single-decision result translate to sustained pressure? |
| Retrieval | After the same eviction, enable automatic restoration vs ordinary reads only | Does bringing evidence back justify the tokens and latency? |
| Representation | At the same location and token cap, show a structured excerpt vs a raw tail | Does the representation improve repairs, not just preserve more identifiers? |
| Persistence | Add earlier project experience to current source, instructions and static analysis vs those same inputs alone | Does history add anything beyond the current checkout? |

These are separate comparisons. Start with importance. File visits, exact
re-reads, returning lines, AST distance and model rankings are observable
signals, **not labels for importance**. What the model says it values and
the effect of following its preference are different quantities.

### First study: one decision, two futures

1. **Sample before seeing outcomes.** Start with real repository repairs
   with a recoverable starting revision, task statement and independent
   acceptance and regression checks. Group retries, forks, copied sessions
   and variants of the same underlying bug into one family. Sample one task
   per family by a recorded seed, regardless of historical success. Report
   counts screened, grouped, eligible and excluded by reason. The claim
   covers eligible repairs, not all conversations.
2. **Freeze a checkpoint.** Use the first pending inference before any edit
   that meets the selection rule below. Save the exact serialized request,
   tool schemas, worktree, tool state, versions and remaining budgets. An
   observation is a call ID and the exact result body the model saw, including
   clipping. It is not a whole file or the uncapped tool log.
3. **Select without hindsight.** Consider nonempty results of completed
   read-only calls before the latest batch. Measure tokens freed by replacing
   each body individually with `[result evicted]` in the serialized request.
   Use the largest group with identical positive savings under the pinned
   tokenizer (ties: earliest first call). Require at least two, then sample
   one uniformly. No later reads, edits, grades or reference answers enter
   selection.
4. **Fork before inference.** Keep the request intact in one branch; replace
   only that body in the other. Preserve the call, arguments, ID, position
   and every other message. Randomize which runs first. Start independent
   isolated continuations with identical model settings, tools, context
   ceiling and remaining call, output-token and time limits. Allow normal
   re-reads in both. Do not replay the recorded future or inject a reminder.
5. **Grade blind.** Apply only the submitted production changes to a fresh
   base in a separate sandbox. Success means finishing within budget and
   passing all hidden acceptance and regression checks. Timeout, exhausted
   budget, invalid submission or an unverified claim without a patch scores
   zero. A provider outage or broken grader is missing data, not a model loss.

For frozen state `s` and observation `x`, define retention value as
`U(s,x) = P(pass | keep x at s) − P(pass | evict x at s)` over fresh model
draws with that recovery contract. Positive means keeping helps; negative
means eviction helps. This includes the change in prompt length and any
work needed to recover. It does **not** isolate semantic content, measure
permanent loss or identify the model's internal beliefs.

Estimate mean retention value across families. One win, tie or loss is not
a ground-truth label for `x`. A near-zero average can hide useful and harmful
observations. Test ranking directly on fresh families: `pass(drop lowest) −
pass(drop oldest)`. Rank the same eligible group from the frozen prefix
without showing the ranking to the solver. When policies agree, share the
continuation and count a tie. Report disagreement frequency and charge
ranking overhead in the full policy trial.

### When to trust the measurement

The numerical margins below are proposals for review, not estimates from
the pilots. Five percentage points (pp) is one additional repair per 20
tasks. Require control drift smaller than half that.

| Check | Required evidence | If it fails |
|---|---|---|
| Replay integrity | Every restored prefix, including already clipped results, matches byte for byte. Workspace and budget digests match. Only the registered span differs after intervention. | Stop. Fix and recapture affected pairs. |
| Grader and isolation | For every task the untouched revision fails its target check and the reference passes all checks. Neither solver can see the grader, reference, other branch or future history. | Quarantine the task before assignment. Later leakage invalidates the affected comparison. |
| A/A | Fork identical requests through both paths. The 95% interval for *second minus first* success lies wholly inside ±2.5 pp. | Investigate ordering, caches and shared state. Identical generated text is not required. |
| Positive control | On separate fixtures a fresh random value required by a hidden check exists only in one result and cannot be recovered. The lower 95% bound for keeping it exceeds +50 pp. | The setup has not demonstrated sensitivity even to a large known loss. |
| Negative control | On matched fixtures remove an equally long independent decoy instead, keeping the required value. The 95% interval lies wholly inside ±2.5 pp. | Investigate marker, length and position effects before attributing a difference to information. |

An interval too wide to pass a control is **inconclusive**, not a pass and
not proof of bias. Never pool synthetic controls with real repairs.

### Analysis and stopping rules

- **Before unsealing:** commit a run manifest with the single primary
  contrast, population and exclusions, split and artifact hashes, model and
  tool versions, seed, order schedule, budgets, grading rules, price schedule
  and analysis. Use disjoint calibration families to size each study for
  its gate: 10 pp interval width for measurement, at least 80% power at a
  10 pp gain over a 5 pp hurdle for prediction, and separate calculations
  for controls and deployment. Fix family counts and a separately approved
  call and cost ceiling. If infeasible, report that; extra draws on the
  same bugs cannot replace independent families.
- **One primary pair per family.** For binary outcomes report all four
  paired counts. Let `W` and `L` count treatment-only and control-only
  passes among `N` families, including ties in `N`. Estimate `(W − L) / N`.
  Form a conservative 95% interval by subtracting the separate 97.5% exact
  binomial intervals for `W/N` and `L/N` (lower minus upper, upper minus
  lower). This retains uncertainty even with no discordant pairs. Extra
  checkpoints, repetitions and order reversals are sensitivity checks only.
- **No selective retries or early wins.** Log all attempts. For infrastructure
  failure rerun the whole pair once from its checkpoint within the ceiling;
  retain the original cost. Bound unresolved pairs as wins and as losses;
  advance only if both analyses pass. Stop on leakage, unplanned state or
  model changes, or the ceiling. A changed protocol needs a new holdout.
- **Report costs and harms.** Alongside success report fresh, cached and
  generated tokens, tool calls, re-exposure, elapsed time and false success
  claims per start. Cost per verified repair is total price-equivalent spend
  for all assigned tasks, including failures, retries and policy inference,
  divided by verified passes. Charge shared work once per standalone policy.
  Report retrieval and indexing overhead separately. No passes means no
  finite cost per repair. Proxy gains alone never justify deployment.

### Phase gates

| Phase | Evidence needed to advance |
|---|---|
| 0 · Design | Review the target population, first contrast, margins and stop rules here. Approval of a design does not approve spending. |
| 1 · Dataset | Publish a de-identified inclusion ledger and family-disjoint calibration and sealed evaluation splits. Keep raw transcripts private. Audit revisions, timestamps, duplicates and withheld solutions; reserve fresh families for each decision. |
| 2 · Replay | Pass integrity, isolation and grader checks. Demonstrate that an altered cutoff, leaked answer and missing grade are detected rather than scored as ordinary outcomes. |
| 3 · Measurement | Pass all three live controls before interpreting mean retention value. Require a 95% interval at most 10 pp wide. Precision, not a positive sign, is the gate. |
| 4 · Prediction | Advance the registered predictor only if the lower 95% bound on its matched gain over recency exceeds 5 pp. If the upper bound is at most 5 pp, reject the proposed gain. Otherwise inconclusive. |
| 5 · Policy | On untouched tasks under sustained pressure, require a success difference lower bound above −2 pp and a cost-per-repair ratio upper bound below 0.90 vs stock Jackal. Use 95% intervals, resampling paired families for cost; undefined ratios cannot pass. Test retrieval and representation separately before combining them. |
| 6 · Transfer | Repeat the policy gate against the same policy without history. Only sessions from other task families finished before the target began may supply memory. Freeze the checkout as of that time. Report unseen repositories separately; within-project gains do not establish transfer to new projects. |

If a gate is missed, retain the baseline. A new hypothesis can use the old
results for development, not confirmation. In particular, a rule already
in the target checkout is available to **both** arms of a history trial.

## Phase 1: historical task ledger

The [public ledger](scripts/task_dataset_v1/ledger.csv) has one row per
repair-like user record, including rejections and copies. The [manifest](scripts/task_dataset_v1/manifest.json)
accounts for the remaining records, source gaps, script hashes, split counts
and private partition hashes. **A reservation is not an eligible task.**
`selected=1` means one representative for an isolated replay audit, not a
passing grader. No model, network, historical shell command or candidate code
is run by the miner.

Run from the checkout root in OMP Python eval with the three sibling
repositories and local archives. Use a new output directory on each run:

```python
import sys
from pathlib import Path
sys.path.insert(0, 'scripts')
import task_mining
output = Path('scripts/task_dataset_v1')
private, report = await task_mining.run(archive, output)
task_mining.verify(output, private)
```

For an existing public snapshot, `task_mining.verify(output)` checks the
ledger hash, coverage, exclusions, family isolation and selection counts.
The optional private directory also verifies the locator seals. It lives in
a fresh owner-only directory under `/var/tmp`, outside Git. Preserve it
privately: it contains the ID key and separate calibration, sealed and
excluded indexes. Each locator identifies a source, turn, timestamp and
prompt digest, not a copy of the prompt. Resolve it only through the
corresponding archive reader, checking the digest before use. Do not open
sealed tasks for development. Reusing `key=(private / 'id.key').read_bytes()`
reproduces opaque IDs on unchanged inputs; the local histories are live.

### Reading the eligibility decisions

- **Coverage.** OMP parent sessions, Pi checkout roots (also Jackal's `app`
  and `agent-next/.jac-tui`), project Jackal transcripts and readable Claude
  turns come through the archive adapter. Codex contributes interactive
  first prompts and starting revisions from its local index only. A stream
  with no readable turns is a gap. The UTC cutoff is exclusive.
- **Screen.** Failure or repair wording opens a ledger row. Filter likely
  automation, reviews, multi-ticket requests and requests without a technical
  anchor (file, test, diagnostic, identifier, issue or command). Quarantine
  prior development sessions, including the December Jackal and Rune example
  windows, and known pilot references. These are heuristics, not human labels.
- **Evidence.** Inspect a single same-turn commit receipt or, absent one, a
  unique subsequent local issue closure. This allows an unsuccessful session
  to have a later reference. A recorded HEAD must agree with the single
  parent; otherwise the parent is an inferred base, not proof of a clean
  starting worktree. Reject missing objects, time conflicts and visible
  reference or patch clues. Require production changes, a test with an added
  assertion and a different unchanged sibling suite. `evidence` reports the
  first blocking check. Only Phase 2 can show the target fails before the fix,
  passes after it and actually checks the requested behavior.
- **Families.** Merge transitively on stream, ticket, common reference,
  repeated requests and long near-copies (at least 20 words, four-word
  Jaccard similarity ≥0.8). Development contamination excludes the family.
  This can over-group unrelated tasks or miss paraphrases; audit before use.
  Seed 64173 selects at most one static candidate per family and orders
  families separately with and without candidates. Reserve about a fifth
  of each nonempty group for calibration (minimum one) and seal the rest.
  Incomplete reserves are for later qualification only. Never count them
  against the control sample requirement or reuse a family across decisions.

## Run from the checkout root

```sh
python3 scripts/context_experiments.py baseline terra prewalk
python3 scripts/context_experiments.py E04
python3 scripts/context_experiments.py E07
python3 scripts/context_experiments.py E01 --input /path/to/labelled.jsonl --tokens 256
```

Redirect stdout to a new JSON file per run. Reports include input and runner SHA-256, arguments, paired scores by issue (control first), treatment minus control, and a percentile interval from 2,000 issue bootstrap samples (seed 42). Repeated observations are averaged within issue. A single issue has no interval. No model calls or patch execution. E01 requires `tiktoken` (tested with 0.12.0); cache `o200k_base` before disconnected use. Keep raw logs and private results outside version control.

| Command | Control → treatment | Endpoint |
|---|---|---|
| baseline | Two `comparison` labels from `scripts/swe_context_results.csv`, not necessarily distinct executions | Recorded pass on shared issues; estimated spend including failures divided by passes |
| E01 | Raw tail → runner summary, unique failure lines, remaining tail | Both summary and a labelled failing ID survive the same token budget |
| E04 | Uniform draw from tests broken once → most frequently broken test with at least two prior failures | Expected vs observed regression detection on the same patch |
| E07 | Issue → hypothetical fix | Accepted edit location in top five repository results |

E04 and E07 replay archived observations from `CONTEXT-RESULTS.json`, not new attempts. E04 requires both kinds of history. E07 cannot rule out memorization. `--input` accepts a replacement dataset with the corresponding schema. Baseline requires one row per issue per comparison; unmatched rows are counted but not scored. Do not compare routed aliases as if independently randomized.

E01 needs independently labelled long failed outputs, not included in the aggregate pilot results. One JSON object per observation, with ANSI stripped, summary without decorative separators and exact nonempty IDs. Example schema (short outputs are excluded):

```json
{"issue":"forms-1","output":"FAILED forms.py::test_default\n1 failed in 0.10s","summary":"1 failed in 0.10s","failed_ids":["forms.py::test_default"]}
```

Missing or multiple recognizable summaries fall back to the tail. This measures retention, not verdict accuracy. Use the [trajectory sampling protocol](CONTEXT-RESEARCH.md#trajectory-sample) for fresh labels; report runner and repository breakdowns before generalizing.

## Promotion plan

Historical pilot sequence. For new work the [Phase 0 design](#phase-0-research-design)
sets the order and evidence requirements once approved.

1. Freeze exploratory and held-out issue IDs separately. Start with E01 on fresh logs, E04 on chronological retries with only agent-visible history, E07 on unfamiliar and consistently renamed code. Compare against simple controls before building more policies.
2. For live trials, reuse `scripts/session_bench.py` for historical task preparation and separate grading trees. Run Jackal in isolated disposable environments; a directory alone is not isolation. Keep grading tests and prior solutions inaccessible. Record model version, revision, policy, seed, timing, token categories, estimated cost, patch and independent verdict. Require a spending ceiling before provider calls.
3. Start with 10 matched issues for operational calibration. Randomize arm order, use fresh sessions, equal inference limits and identical raw-output expansion. Blind grading. Count timeouts and invalid patches as unsuccessful; report infrastructure failures separately. Use paired discordance and variance to size confirmation, not pilot point estimates alone.
4. Primary outcome: total spend divided by independently correct, regression-free repairs. Predeclare a correctness non-inferiority margin and minimum cost saving before confirmation. Track false pass claims, expansion and latency. Do not ship on proxy gains or inconclusive safety bounds.
5. After the first three trials: E02 eviction, E03 reconstruction, E05 inherited experience, E06 verification budgets, E08 hierarchical retrieval, E09 companion edits, E10 reasoning allocation. E11 combines winners with leave-one-out comparisons; E12 compares standard and optimized Jackal across model tiers on untouched issues.

## E02: does the solver know which tool outputs it needs?

The primary comparison is **pass rate after removing the lowest-ranked output minus pass rate after removing the highest-ranked output**. Positive favors the solver's ranking. A pass requires a finished submission that passes the independent checks. The other three arms are unchanged context, a uniform random eligible output, and the oldest eligible output. Random and oldest can coincide with a ranked choice. They still get independent continuations; the report excludes identical removals from direct policy contrasts.

This is a short-horizon experiment, not a production eviction policy. Each of the seven `scripts/session_tasks.json` tasks gets one read-only investigation. At the first two consecutive eligible decision points we freeze Jackal's request, the immutable task tree and its digest, the tool definitions and the remaining budget. No command replay. A separate inference on that request ranks the eligible IDs. The solver never sees the ranking or an explanation. Only one result body is replaced; the call, arguments and ID stay intact. Re-reading is allowed.

Investigation results are windowed to 256 `o200k_base` tokens plus a truncation marker. Candidates must be successful truncated commands from **before** the latest batch, so the model has already seen them. Within each checkpoint we use the most common exact token length, including the marker (ties prefer first seen). Require at least two candidates. “Full” means all visible windows, not the unbounded logs. Matching these lengths doesn't guarantee identical provider billing after JSON serialization.

Jackal's native loop runs only `run_command` in an offline Bubblewrap namespace. Each continuation gets a writable copy, five command batches of up to four commands, 2,048 tokens per new result, then final submission. Python checks are available; native compilation is only at grading. The model is `gpt-6.1-terra` at low effort via fresh, tool-disabled `codex exec` requests, not a long-lived Codex session. Three repetitions per arm per checkpoint give 210 attempts, randomized with seed 64173. **Seven tasks**, not 210 independent samples. The two checkpoints share history and the two runtime tasks also share code.

### Reproduce

Use Linux with user namespaces, Bubblewrap, `prlimit`, Python 3.12+, `tiktoken` (0.12.0), Codex CLI with a ChatGPT login, the three sibling histories described in [the session benchmark](FUSION-RESEARCH.md#session-benchmark-seven-historical-development-tasks), and an approved isolated grading worker. No API key is needed. The required call cap includes exploration, ranking and interrupted dispatches. It limits calls, **not** tokens or subscription quota. Check the account's spend settings before starting. Raw states, requests, patches and logs stay outside the checkout.

```sh
(cd app && neojac install --frozen && neojac build ablation -o .jac/bin/ablation --release)
python3 -m unittest discover -s scripts -p 'test_ablation*.py'
R=$(mktemp -d /var/tmp/jackal-eviction.XXXXXXXX)
python3 scripts/ablation.py capture "$R" --max-calls 1400
python3 scripts/ablation.py solve "$R" --max-calls 1400
python3 scripts/ablation_grade.py run "$R" --controls --worker neojac-codex
python3 scripts/ablation_grade.py run "$R" --max 30 --batches 7 --worker neojac-codex
python3 scripts/ablation_grade.py status "$R"
python3 scripts/ablation_report.py "$R" --csv "$R/results.csv" > "$R/report.json"
```

Resume with the same commands, output directory and build. Completed tasks and branches are skipped. The runner refuses a changed manifest or task tree. Tool windows and model outputs are untrusted: do not apply or run the resulting patches in a developer checkout.

Grading uses `compute` on a free Linux worker with neojac 0.8.4, user/mount namespaces and the session benchmark dependencies. Use `stage` instead of `run` to inspect a batch before upload, then `run "$R" --batch NAME`. Only the grader, task trees, blinded production changes and manifest go to the worker. Each task requires a failing baseline and passing reference. Empty patches, invalid changes and unfinished attempts count as failures. Infrastructure errors stay unscored; inspect `status` before interpreting the report. Identical production changes within one batch share a verdict.

### E02 pilot — 2026-12-31

**The ranking did not identify which outputs needed to stay visible.** Removing the most important result led to more passing submissions, not fewer. Don't reverse the heuristic on this evidence: only three tasks had a nonzero net difference. This experiment changed one small window on a read-only prefix with cheap re-reads; it didn't test sustained memory pressure or evict test failures.

All 14 controls behaved as expected. [Per-continuation data](scripts/ablation_results.csv) covers 42 complete groups, with 40 passes, 168 failures and two invalid patches across 210 finished submissions. Both invalid patches included bytecode from `py_compile`; both also failed when graded separately without the generated files. No missing or duplicate cells.

| Output removed | Passes / 42 | Evidence seen again | Mean tokens | Median seconds | Repeated calls¹ | False claims / claims | USD² / pass |
|---|---:|---:|---:|---:|---:|---:|---:|
| None | 6 | — | 131,695 | 48.4 | 7 | 10 / 10 | 0.591 |
| Highest ranked | 12 | 25 | 132,353 | 47.1 | 8 | 8 / 12 | 0.293 |
| Lowest ranked | 6 | 9 | 128,157 | 45.5 | 5 | 10 / 11 | 0.565 |
| Random | 8 | 17 | 131,245 | 49.4 | 7 | 11 / 11 | 0.434 |
| Oldest | 8 | 10 | 132,238 | 50.8 | 9 | 9 / 11 | 0.444 |

¹ Total tool calls repeating the exact earlier name and arguments, including earlier continuation calls. A claim is an explicit `solved=true`, not a judgment of the prose.

² Continuation-only API-equivalent cost, including failures, not a bill. Tokens include repeated prompt input, cached input and output across decisions. The same ChatGPT subscription supplied 1,251 of 1,400 allowed calls: 24 investigation, 14 ranking, 1,186 scored continuation decisions and 27 calls in interrupted attempts. An unexpected Codex event stopped one solve batch; unfinished branches restarted from their checkpoints. Total equivalent $18.24 ($17.47 scored continuations) at $1/$0.05/$5 per million fresh/cached/output tokens. Driver SHA-256 `61925578084d9c45fda0663adb3bc31acc6b5a56a15b79c3962b7c7ac4555812`.

**Paired result.** Lowest minus highest: **−14.3 percentage points**. Five pairs passed both, seven passed only after removing the highest, one only after removing the lowest, and 29 passed neither. The task bootstrap interval was −33.3 to −2.4 points (10,000 resamples, seed 0), but with so few tasks the interval is unreliable. The exact two-sided task sign-flip test gave `p = 0.25`. `layout-loop` accounted for four of the six net passes; `credentials` and `dependency-recovery` accounted for one each. `credentials` alone supplied 27 of all 40 passes. No policy change.

**What the model called important.** Across consecutive checkpoints, 27 of 29 comparable ID pairs kept their relative order. In full context, top-ranked evidence appeared in later tool arguments before being shown again in 4/42 runs versus 0/42 for the bottom rank. A distinctive line from the top result also reappeared in later tool output in 17/42 runs versus 6/42 for the bottom result, even without eviction. After subtracting this baseline, the extra top-versus-bottom reappearance gap was 11.9 points (task bootstrap −7.1 to 42.9). A matching line doesn't establish intentional retrieval. The proxy uses unique prefix lines of at least 24 characters; six bottom-ranked windows had none. No branch exactly repeated the removed command.

On `layout-loop`, the same source excerpt ranked first at both checkpoints. All six branches assigned to remove the highest-ranked result saw it again on their **first** tool call. All six full-context branches saw it again too. A useful next test is to vary the cost of re-reading independently of rank, on more tasks of intermediate difficulty.

## E02b: does the cost of recovering evidence matter?

Cross the highest and lowest ranked evictions with **cheap** (show new reads normally) and **restricted** (withhold returning evidence). The primary endpoint is the difference in pass-rate effects: `(cheap − restricted) after highest eviction − (cheap − restricted) after lowest eviction`. A positive number favors prioritizing recoverability for high-ranked outputs. Use all task/checkpoint/repetition groups, equal weight per task, a task bootstrap and a two-sided task sign-flip test. Report the subset where the restriction activated separately. Neither arm tests keeping the original output.

Use the frozen E02 investigations and ranks, not the previous repair trajectories. Randomize the 84 new starts and the order of each split (seed 64201). Both access conditions follow one trajectory until an evicted line would return. Immediately before that inference, stop the driver and fork the request, `/work` tree and remaining step and time budgets. Both children start with a fresh `/tmp`. No command replay. If the evidence never returns there is no intervention: publish the same outcome for both conditions, with zero paired difference. The 168 condition records are not 168 independent repairs.

Match complete tool-output lines after removing common search/line-number prefixes and normalizing whitespace. Keep lines of at least 24 characters absent from other prefix outputs and earlier command lines. Apply the filter after windowing, to all post-eviction tool results on every inference. Replace only matched lines with `[line withheld]`; leave other lines, exit status, command arguments and the files themselves alone. A hit need not be an intentional read. Short, paraphrased or transformed text can still get through. This manipulates access to evidence, not a dollar price or a ban on particular commands.

Given `R` from E02 capture and the **same** driver binary:

```sh
S=$(mktemp -d /var/tmp/jackal-recovery.XXXXXXXX)
python3 scripts/recovery.py "$R" "$S" --binary app/.jac/bin/ablation --max-calls 1050
python3 scripts/ablation_grade.py run "$S" --controls --worker neojac-codex
python3 scripts/ablation_grade.py run "$S" --batches 6 --worker neojac-codex
python3 scripts/recovery_report.py "$S" --csv "$S/results.csv" > "$S/report.json"
```

The same isolation, grading and spending precautions apply. The report requires all four conditions, checks fork agreement and visible evidence, and counts the common inference prefix once in aggregate usage. Per-condition usage includes that prefix.

### E02b pilot — 2026-12-31

**Rank predicted which evidence would resurface. It did not reliably predict which evidence would change the repair.** All 14 grading controls validated. [Primary data](scripts/recovery_results.csv): 84 starts, 41 splits and 43 shared outcomes. All 168 condition records finished and were scored (31 passes, 132 failures, five invalid patches). Removing generated Python bytecode and regrading those five separately yielded five failures. No matching lines remained visible under restriction.

| Removed | Access | Passed / 42 | Passed when split | Later matching calls | All tool calls | Mean tokens | Median seconds |
|---|---|---:|---:|---:|---:|---:|---:|
| Highest | Cheap | 10 | 7/33 | 35 | 560 | 129,092 | 43.1 |
| Highest | Restricted | 7 | 4/33 | 67 | 605 | 131,496 | 40.3 |
| Lowest | Cheap | 7 | 0/8 | 16 | 562 | 128,845 | 42.3 |
| Lowest | Restricted | 7 | 0/8 | 19 | 569 | 128,053 | 41.7 |

High-ranked evidence returned in 33/42 starts versus 8/42 for low-ranked evidence. Six low-ranked windows had no distinctive lines; even excluding those groups, the counts were 30/36 versus 8/36. “Later matching calls” counts commands returning matching lines **after** the triggering batch, before masking. For the top rank the same number of runs (19 per condition) had further matches, but there were 32 more such calls when the lines were withheld. This is evidence of extra work, not proof of deliberate retrieval.

The primary interaction was **+7.1 percentage points** (task bootstrap 95% interval −7.1 to +28.6; exact sign-flip `p = 1.0`). Four high-rank pairs passed only with cheap recovery, all on `layout-loop`; one passed only under restriction, on `dependency-recovery`. Every low-rank pair tied, and both conditions failed in all eight that actually split. The seven tasks included three with no passes and one with no failures. Without `layout-loop` the interaction was −2.8 points. Don't infer safety of eviction from this small, uneven sample.

### Post-hoc check: reverse execution order

The second branch won all five discordant pairs. We therefore ran both branches again in reverse order for all 37 first-batch forks with an unchanged workspace, using the saved tool messages without executing their commands again. Each continuation got the remaining five decisions and a fresh wall-clock allowance. This is a sensitivity check with fresh model draws, not independent confirmation.

```sh
python3 scripts/recovery_order.py "$R" "$S" --binary app/.jac/bin/ablation --max-calls 1050
python3 scripts/ablation_grade.py run "$S/order" --controls --worker neojac-codex
python3 scripts/ablation_grade.py run "$S/order" --batches 3 --worker neojac-codex
python3 scripts/recovery_order.py "$R" "$S" --max-calls 1050 --csv "$S/order.csv"
```

[Order-check data](scripts/recovery_order_results.csv) includes all 74 graded continuations. Re-windowing an already clipped output shifted a newline at the truncation marker in 14 pairs. The runner now preserves restored windows. We kept the original measurements, flagged those 14 mismatches and excluded them plus four other clipped prefixes from the strict comparison. Within each primary fork the two branches shared the same source and cutoff.

Of the 19 untruncated pairs, 18 removed the highest-ranked output. Their cheap versus restricted passes went from **5 vs 1** to **2 vs 2**. The one low-rank pair failed both ways both times. The reversal did not reproduce the advantage; it cannot distinguish sampling noise from order effects. No production policy changed.

The main run used 658 calls ($9.86 API equivalent); reversal used 340 ($5.52). Total: **998 of 1,050** allowed calls on the subscription, excluding the earlier investigation. No paid API fallback.
