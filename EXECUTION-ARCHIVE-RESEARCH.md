# Jackal execution history: v1

Decision: don't inject past commands by default. Test diagnostic-specific retrieval before building a persistent service. The next-file signal is measurable but small; compare it against repository-local static dependencies before spending prompt tokens.

## Reproduction and privacy

Run from the checkout root in OMP Python eval (3.14+, local Codex CLI and history):

```python
import sys
sys.path.insert(0, 'scripts')
import execution_experiments as experiments
print(await experiments.run(archive))
```

Each run creates a new UTC-stamped `scripts/execution_corpus_v1_*` directory containing aggregate JSON and distribution and retry CSVs. No commands, file paths from history, transcript bodies or content fingerprints are exported. The private source archives are live, not frozen: reruns can differ. `scripts/execution_corpus_baseline_v1.json` preserves the original pre-experiment profile (30,201 calls; 58,976,525 bytes). The first experiment snapshot is `scripts/execution_corpus_v1_2026-12-28T21-42-45.848957+00-00/`.

## Coverage

May 11–December 28, 2026. 429 streams including children: 102 OMP, 294 Pi, 25 Codex and eight Jackal. Jackal supplied user events but no paired calls. No matching Claude history was found. Pi discovery uses the checkout and two known subdirectories. Codex shell executions come from thread/read; 255 other activities aren't counted as command output. Exclude copied operations by source, call ID, timestamp (stream fallback), tool and arguments; 2,480 Pi copies removed. 30,215 calls, 62 unpaired, 31 paired without text. The 30,122 exposed text results total 58,989,525 bytes; 18,171,249 bytes after exact deduplication and independent level-3 Zstandard compression. This excludes metadata and indexes. Source tools may truncate text.

## Five experiments

1. **Command normalization.** 1,140 reported errors among 19,085 shell operations. Group by source, explicit cwd and command. Replace path-like tokens, selected filenames, numbers and long hexadecimal words; preserve switches and subcommands. Of 1,079 exact signatures, three recur across parent sessions (16 errors). Of 1,043 templates, 13 recur (50 errors). This is a lexical heuristic, not shell equivalence. Missing cwd and complex shell scripts limit precision.
2. **Diagnostic clustering.** 807 distinct nonempty error texts; 31 repeat across parent sessions (316 failures). Child streams are grouped by parent here, unlike stream counts in the baseline. Match the first E-prefixed four-digit code, otherwise the first matching error family in rule order. 325 classified failures, 38 groups, 20 recurrent groups covering 307 failures. 815 remain unclassified. The largest labels were missing file (101), numbered codes combined (72) and timeout (58). Repeated output may be boilerplate; a shared label is not a shared root cause.
3. **Recovery sequences.** Within the same stream and user turn, take the next completed same-template shell operation after a failure, excluding overlapping pairs. Of 119 retries, 67 reported success: 42/84 identical and 25/35 changed commands. 48/91 with a successful edit/write tool result between completions succeeded versus 19/28 without one. Shell edits are invisible to this flag. Changed paths may mean different tests. No claim of causal repair or test coverage. This differs from the baseline exact-command retry counter, which skips other template variants and includes timestamped Codex retries.
4. **Next-file prediction.** Rank up to five destinations by historical transition frequency from the current file. Compare with the five most frequent historical destinations excluding the current file. Use adjacent successful, non-overlapping, distinct file reads in a turn; strip line selectors and repository prefixes, exclude URIs and extensionless paths. Of 1,888 transitions, 1,043 had a previously seen source with outgoing edges. 112 hits (5.93%) versus 88 (4.66%) for popularity. Abstentions count as misses. Relative paths may alias across working directories. This measures the next recorded read, not the file needed to solve a task.
5. **Cross-session reuse.** Require a past reported success after the same command template and classified diagnostic. Only 1/1,066 eligible failures had such evidence. Of 35 classified successful retries, none reproduced an earlier matching successful command exactly. This measures coverage of one strict rule, not preventability or the value of all memory.

For experiments 3–5, exclude Codex grouped items from shell ordering and use timestamped, same-turn pairs. For 4–5 freeze training at the earliest scored invocation in each parent session. Only other sessions whose last scored completion strictly precedes that boundary contribute. No future events or current-session targets train the predictor. These are observational counts, not independent trials or live model outcomes.
