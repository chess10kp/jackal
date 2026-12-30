# Jackal context experiments

Keep research in this repository. `scripts/context_experiments.py` compares paired observations; `app/` owns production policies. No experimental policy is enabled by running an analysis. [Original pilots](CONTEXT-RESEARCH.md) provide hypotheses, not independent validation.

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

1. Freeze exploratory and held-out issue IDs separately. Start with E01 on fresh logs, E04 on chronological retries with only agent-visible history, E07 on unfamiliar and consistently renamed code. Compare against simple controls before building more policies.
2. For live trials, reuse `scripts/session_bench.py` for historical task preparation and separate grading trees. Run Jackal in isolated disposable environments; a directory alone is not isolation. Keep grading tests and prior solutions inaccessible. Record model version, revision, policy, seed, timing, token categories, estimated cost, patch and independent verdict. Require a spending ceiling before provider calls.
3. Start with 10 matched issues for operational calibration. Randomize arm order, use fresh sessions, equal inference limits and identical raw-output expansion. Blind grading. Count timeouts and invalid patches as unsuccessful; report infrastructure failures separately. Use paired discordance and variance to size confirmation, not pilot point estimates alone.
4. Primary outcome: total spend divided by independently correct, regression-free repairs. Predeclare a correctness non-inferiority margin and minimum cost saving before confirmation. Track false pass claims, expansion and latency. Do not ship on proxy gains or inconclusive safety bounds.
5. After the first three trials: E02 eviction, E03 reconstruction, E05 inherited experience, E06 verification budgets, E08 hierarchical retrieval, E09 companion edits, E10 reasoning allocation. E11 combines winners with leave-one-out comparisons; E12 compares standard and optimized Jackal across model tiers on untouched issues.
