"""Analyze the paired memory ablation pilot stored as ROOT/runs/ID/{result,grade}.json.

    python3 scripts/ablation_report.py ROOT [--csv metrics.csv] > report.json

The JSON report goes to stdout; --csv writes one compact public row per attempt (no ids of
observations, no tool arguments, no tool results, no grade details). Every paired contrast is
b - a within one task/checkpoint/repetition, averaged per task, then equally across tasks, and
resampled by task. The primary contrast is (highest, lowest): positive means the branch that
lost its lowest-ranked observation did better than the branch that lost its highest-ranked one.
"""
import argparse
import csv
import json
import random
import re
import sys
from collections import Counter, defaultdict
from itertools import product
from pathlib import Path
from statistics import fmean, mean, median

HERE = Path(__file__).resolve().parent
TASKS = tuple(json.loads((HERE / 'session_tasks.json').read_text()))
CHECKPOINTS = ('early', 'late')
REPETITIONS = (0, 1, 2)
ARMS = ('full', 'highest', 'lowest', 'random', 'oldest')
EVICTED = ARMS[1:]
STATUSES = ('finished', 'limit', 'timeout', 'invalid', 'infra')
VERDICTS = ('pass', 'fail', 'invalid', 'infra')
PRIMARY = ('highest', 'lowest')
# 'evicted' is the per-group mean of all four eviction arms (all four must be scored).
COMPARISONS = (PRIMARY, ('highest', 'random'), ('highest', 'oldest'), ('lowest', 'random'),
               ('lowest', 'oldest'), ('random', 'oldest'),
               *((arm, 'full') for arm in EVICTED), ('evicted', 'full'))
METRICS = ('success', 'false_claim', 'usd', 'seconds', 'tokens', 'calls', 'repeated_calls')
BOOTSTRAP = 10000
MIN_LINE = 24
PATH_KEYS = ('path', 'file_path', 'file', 'filename')
HASHLINE = re.compile(r'^\d+:[0-9a-f]+\|')

DEFINITIONS = {
    'scored': 'readable result whose arm assignment validates, status and verdict are not infra, '
              'grade.json exists, the task/checkpoint/repetition/arm cell has no other scorable '
              'attempt, and every non-infra attempt of the task/checkpoint/repetition shares one '
              'observation list and prefix call sequence',
    'success': "grade verdict 'pass' AND result status 'finished'; every other scored attempt is "
               "a failure (limit, timeout and verdict 'invalid' included)",
    'false_claim': 'claim is true and the attempt is not a success',
    'tokens': 'fresh + cached + output',
    'repeated_calls': 'continuation calls whose name and canonical JSON args equal an earlier call '
                      'in before or after',
    'evidence_lines': f'distinct lines of one observation result, with any N:HH| hashline prefix '
                      f'removed and whitespace stripped, of at least {MIN_LINE} characters, that '
                      f'occur in no other prefix result and in no prefix tool argument',
    'reread_exact': 'a continuation call with the same name and canonical args as the call that '
                    'produced the observation',
    'reread_target': f'a continuation call with the same name and the same first string argument '
                     f'among {list(PATH_KEYS)} (exact args when none is present)',
    'reexposed': 'an evidence line appears in a continuation tool result of any tool',
    'reused': 'an evidence line appears verbatim inside the string arguments of a continuation '
              'call before any continuation result re-exposed that line; for an evicted '
              'observation this is use without re-exposure (leak or recall, not recovery)',
    'referenced': 'reused or reread_target',
    'calls_to_recover': 'zero-based index of the first continuation call that is reread_target or '
                        'reexposes evidence of the evicted observation',
    'recovered': 'reread_target or reexposed for the evicted observation',
    'extra_reexposure': 'difference in re-exposure after eviction (highest minus lowest) '
                        'minus the same difference when both are still visible, in matched triples',
    'delta': 'b - a per task/checkpoint/repetition; pairs where both arms evicted the same '
             'observation are excluded as identical treatments',
    'estimate': 'mean over tasks of the per-task mean delta (equal task weight); pooled is the '
                'unweighted mean over pairs',
    'ci95': f'percentile bootstrap over tasks, {BOOTSTRAP} resamples, seed 0',
    'sign_flip_p': 'exact two-sided sign-flip test on per-task mean success deltas',
    'bounds': 'estimate over all expected groups with missing or unscored outcomes imputed as '
              'worst (lower) and best (upper) case for b',
}
LIMITS = [
    'Tasks are the only independent unit; with at most seven clusters the bootstrap interval is '
    'coarse and usually too narrow, and the sign-flip p-value cannot fall below 2 / 2**tasks.',
    'Checkpoints and repetitions of one task share code, prompt and often prefix; they are not '
    'independent replications.',
    'Reuse and recovery proxies see only tool calls and tool results. Hidden reasoning, assistant '
    'text, paraphrase, short lines and hashline-anchor-only edits are invisible, so reuse is a '
    'lower bound.',
    'Secondary comparisons and metrics have no multiplicity correction; this is a calibration '
    'pilot.',
]


def num(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and value >= 0


def is_call(call):
    return (isinstance(call, dict) and isinstance(call.get('id'), str)
            and isinstance(call.get('name'), str) and isinstance(call.get('args'), dict)
            and isinstance(call.get('content'), str))


def schema(result):
    if not isinstance(result, dict):
        return ['result is not an object']
    checks = dict(
        task=lambda v: v in TASKS, checkpoint=lambda v: v in CHECKPOINTS,
        repetition=lambda v: type(v) is int and v in REPETITIONS, arm=lambda v: v in ARMS,
        status=lambda v: v in STATUSES, claim=lambda v: v is True or v is False or v is None,
        removed=lambda v: v is None or isinstance(v, str), model=lambda v: isinstance(v, str),
        observations=lambda v: isinstance(v, list) and all(
            isinstance(o, dict) and isinstance(o.get('id'), str) and type(o.get('tokens')) is int
            and type(o.get('rank')) is int and o['rank'] >= 1 for o in v),
        before=lambda v: isinstance(v, list) and all(map(is_call, v)),
        after=lambda v: isinstance(v, list) and all(map(is_call, v)),
        **{key: num for key in ('removed_tokens', 'seconds', 'fresh', 'cached', 'output', 'usd')})
    bad = [f'bad {key}' for key, ok in checks.items() if not ok(result.get(key))]
    if not bad:
        obs = result['observations']
        if len({o['id'] for o in obs}) < len(obs) or len({o['rank'] for o in obs}) < len(obs):
            bad.append('duplicate observation id or rank')
        if len({c['id'] for c in result['before']}) < len(result['before']):
            bad.append('duplicate prefix call id')
    return bad


def assignment(result):
    obs = {o['id']: o for o in result['observations']}
    order = [c['id'] for c in result['before'] if c['id'] in obs]
    bad = [] if len(order) == len(obs) else ['observation absent from before']
    arm, removed = result['arm'], result['removed']
    if arm == 'full':
        return bad + (['full arm removed an observation']
                      if removed is not None or result['removed_tokens'] else [])
    if removed not in obs:
        return bad + ['removed id is not an eligible observation']
    if result['removed_tokens'] != obs[removed]['tokens']:
        bad.append('removed_tokens differs from observation tokens')
    ranks = sorted(o['rank'] for o in obs.values())
    expected = dict(highest=ranks[0], lowest=ranks[-1]).get(arm)
    if expected is not None and obs[removed]['rank'] != expected:
        bad.append(f'{arm} arm removed rank {obs[removed]["rank"]}, expected {expected}')
    if arm == 'oldest' and order and removed != order[0]:
        bad.append('oldest arm did not remove the earliest eligible observation')
    return bad


def fingerprint(result):
    return (tuple(sorted((o['id'], o['tokens'], o['rank']) for o in result['observations'])),
            tuple((c['id'], call_key(c), c['content']) for c in result['before']))


def call_key(call):
    return call['name'], json.dumps(call['args'], sort_keys=True)


def target(call):
    for key in PATH_KEYS:
        if isinstance(call['args'].get(key), str):
            return call['name'], call['args'][key]
    return call_key(call)


def lines(text):
    return {s for s in (HASHLINE.sub('', line).strip() for line in text.splitlines())
            if len(s) >= MIN_LINE}


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for item in value.values():
            yield from strings(item)
    elif isinstance(value, list):
        for item in value:
            yield from strings(item)


def behavior(result):
    before, after = result['before'], result['after']
    seen, repeated = set(map(call_key, before)), 0
    for call in after:
        key = call_key(call)
        repeated += key in seen
        seen.add(key)
    calls = {c['id']: c for c in before}
    shared = Counter(line for c in before for line in lines(c['content']))
    written = {line for c in before for s in strings(c['args']) for line in lines(s)}
    args = ['\n'.join(strings(c['args'])) for c in after]
    results = [lines(c['content']) for c in after]

    def follow(oid):
        origin = calls[oid]
        evidence = {line for line in lines(origin['content'])
                    if shared[line] == 1 and line not in written}
        out = dict(evidence_lines=len(evidence), reread_exact=False, reread_target=False,
                   reexposed=False, reused=False, calls_to_recover=None)
        fresh = set()
        for index, call in enumerate(after):
            if any(line in args[index] for line in evidence - fresh):
                out['reused'] = True
            out['reread_exact'] |= call_key(call) == call_key(origin)
            hit = target(call) == target(origin)
            out['reread_target'] |= hit
            exposed = results[index] & evidence
            out['reexposed'] |= bool(exposed)
            fresh |= exposed
            if out['calls_to_recover'] is None and (hit or exposed):
                out['calls_to_recover'] = index
        out['referenced'] = out['reused'] or out['reread_target']
        return out

    out = dict(calls=len(after), repeated_calls=repeated)
    if result['removed'] is not None:
        out['removed'] = follow(result['removed'])
    ranked = sorted(result['observations'], key=lambda o: o['rank'])
    if result['arm'] == 'full' and len(ranked) > 1:
        tracked = [follow(o['id']) for o in ranked]
        out['highest'], out['lowest'] = tracked[0], tracked[-1]
        out['eligible_referenced'] = mean(o['referenced'] for o in tracked)
    return out


def read_json(path, problems):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as error:
        problems.append(f'{path.name}: {type(error).__name__}')
        return None


def load(path):
    run = dict(id=path.name, problems=[], fate='unreadable', cell=None)
    result = run['result'] = read_json(path / 'result.json', run['problems'])
    grade = read_json(path / 'grade.json', run['problems'])
    if grade is not None and not (isinstance(grade, dict) and grade.get('verdict') in VERDICTS):
        run['problems'].append('grade.json has no valid verdict')
        grade = None
    run['verdict'] = grade and grade['verdict']
    if result is None:
        run['problems'].append('result.json missing or unreadable')
        return run
    if bad := schema(result):
        run['problems'] += bad
        return run
    run['cell'] = tuple(result[key] for key in ('task', 'checkpoint', 'repetition', 'arm'))
    run['success'] = int(run['verdict'] == 'pass' and result['status'] == 'finished')
    run['metrics'] = dict(
        success=run['success'], false_claim=int(result['claim'] is True and not run['success']),
        usd=result['usd'], seconds=result['seconds'],
        tokens=result['fresh'] + result['cached'] + result['output'])
    if 'infra' in (result['status'], run['verdict']):
        run['fate'] = 'infra'
        return run
    if bad := assignment(result):
        run['problems'] += bad
        run['fate'] = 'misassigned'
        return run
    run['fate'] = 'scored' if run['verdict'] else 'ungraded'
    run['behavior'] = behavior(result)
    run['metrics'].update(calls=run['behavior']['calls'],
                          repeated_calls=run['behavior']['repeated_calls'])
    return run


def r6(value):
    return None if value is None else round(value, 6)


def bootstrap(values):
    if len(values) < 2:
        return None
    if min(values) == max(values):
        return [r6(values[0])] * 2
    rng = random.Random(0)
    stats = sorted(fmean(rng.choices(values, k=len(values))) for _ in range(BOOTSTRAP))
    return [r6(stats[int(0.025 * BOOTSTRAP)]), r6(stats[int(0.975 * BOOTSTRAP) - 1])]


def sign_flip(values):
    if not values or len(values) > 20:
        return None
    observed = abs(mean(values)) - 1e-12
    hits = sum(abs(sum(s * v for s, v in zip(signs, values))) / len(values) >= observed
               for signs in product((1, -1), repeat=len(values)))
    return r6(hits / 2 ** len(values))


def clustered(pairs, interval=True, test=False):
    by_task = defaultdict(list)
    for task, value in pairs:
        by_task[task].append(value)
    if not by_task:
        return dict(estimate=None, pairs=0, tasks=0)
    means = {task: mean(values) for task, values in sorted(by_task.items())}
    out = dict(estimate=r6(mean(means.values())), pooled=r6(mean(v for _, v in pairs)),
               pairs=len(pairs), tasks=len(means))
    if interval:
        out['ci95'] = bootstrap(list(means.values()))
        out['by_task'] = {t: dict(mean=r6(m), n=len(by_task[t])) for t, m in means.items()}
    if test:
        out['sign_flip_p'] = sign_flip(list(means.values()))
    return out


def value(group, arm, metric, fill=None):
    if arm == 'evicted':
        values = [value(group, a, metric, fill) for a in EVICTED]
        return None if None in values else mean(values)
    run = group.get(arm)
    return run['metrics'][metric] if run else fill


def compare(cells, a, b):
    deltas, low, high, tally = defaultdict(list), [], [], Counter()
    same = unpaired = 0
    for key in product(TASKS, CHECKPOINTS, REPETITIONS):
        group = cells.get(key, {})
        if a in group and b in group and group[a]['result']['removed'] == group[b]['result']['removed']:
            same += 1
            continue
        low.append((key[0], value(group, b, 'success', 0) - value(group, a, 'success', 1)))
        high.append((key[0], value(group, b, 'success', 1) - value(group, a, 'success', 0)))
        if value(group, a, 'success') is None or value(group, b, 'success') is None:
            unpaired += 1
            continue
        for metric in METRICS:
            deltas[metric].append((key[0], value(group, b, metric) - value(group, a, metric)))
        if a in ARMS and b in ARMS:
            tally[('neither', 'a_only', 'b_only', 'both')[group[a]['success'] + 2 * group[b]['success']]] += 1
    metrics = {metric: clustered(deltas[metric], test=metric == 'success') for metric in METRICS}
    success = metrics['success']
    success.setdefault('sign_flip_p', None)
    success['bounds'] = [clustered(low, False)['estimate'], clustered(high, False)['estimate']]
    if tally:
        success['discordance'] = {k: tally[k] for k in ('both', 'a_only', 'b_only', 'neither')}
    return dict(a=a, b=b, pairs=len(deltas['success']), unpaired_groups=unpaired,
                same_removal=same, metrics=metrics)


def rate(flags):
    return r6(float(mean(flags))) if flags else None


def summarize_arm(arm, runs):
    scored = [r for r in runs if r['fate'] == 'scored']
    pick = lambda metric: [r['metrics'][metric] for r in scored]
    claims = Counter(json.dumps(r['result']['claim']) for r in scored)
    out = dict(
        attempts=len(runs), fates=dict(sorted(Counter(r['fate'] for r in runs).items())),
        scored=len(scored), passes=sum(pick('success')),
        success=clustered([(r['cell'][0], r['success']) for r in scored]),
        claims=dict(sorted(claims.items())), false_claims=sum(pick('false_claim')),
        pass_not_finished=sum(r['verdict'] == 'pass' and not r['success'] for r in scored),
        usd_total=r6(sum(pick('usd'))), usd_mean=rate(pick('usd')),
        tokens_mean=rate(pick('tokens')), seconds_median=r6(median(pick('seconds'))) if scored else None,
        calls_mean=rate(pick('calls')), repeated_calls_mean=rate(pick('repeated_calls')),
        removed_tokens_mean=rate([r['result']['removed_tokens'] for r in scored]))
    if arm in EVICTED:
        follows = [r['behavior']['removed'] for r in scored]
        recover = [f['calls_to_recover'] for f in follows if f['calls_to_recover'] is not None]
        out['recovery'] = dict(
            {key: rate([f[key] for f in follows]) for key in
             ('reread_exact', 'reread_target', 'reexposed')},
            recovered=rate([f['calls_to_recover'] is not None for f in follows]),
            used_without_reexposure=rate([f['reused'] for f in follows]),
            calls_to_recover_median=median(recover) if recover else None,
            no_evidence_lines=sum(f['evidence_lines'] == 0 for f in follows))
    return out


def full_reuse(cells):
    rows = [(key[0], group['full']['behavior']) for key, group in sorted(cells.items())
            if 'full' in group and 'highest' in group['full']['behavior']]
    out = dict(runs=len(rows))
    for side in ('highest', 'lowest'):
        out[side] = {key: rate([b[side][key] for _, b in rows]) for key in
                     ('reread_exact', 'reread_target', 'reexposed', 'reused', 'referenced')}
        out[side]['no_evidence_lines'] = sum(b[side]['evidence_lines'] == 0 for _, b in rows)
    for key in ('referenced', 'reused', 'reread_target', 'reexposed'):
        out[f'delta_{key}'] = clustered([(t, b['highest'][key] - b['lowest'][key]) for t, b in rows])
    extra = []
    for (task, _, _), group in cells.items():
        if not all(arm in group for arm in ('full', 'highest', 'lowest')):
            continue
        full = group['full']['behavior']
        if 'highest' not in full:
            continue
        high = group['highest']['behavior']['removed']['reexposed'] - full['highest']['reexposed']
        low = group['lowest']['behavior']['removed']['reexposed'] - full['lowest']['reexposed']
        extra.append((task, high - low))
    out['extra_reexposure'] = clustered(extra)
    out['delta'] = 'highest - lowest within the same full-context run'
    out['eligible_referenced_mean'] = rate([b['eligible_referenced'] for _, b in rows])
    return out


def load_root(root):
    runs = Path(root) / 'runs'
    return [load(p) for p in sorted(runs.iterdir()) if p.is_dir()] if runs.is_dir() else []


def analyze(runs):
    """Build the report from load_root output; finalizes each run's fate in place."""
    placed = [r for r in runs if r['cell']]
    by_cell, by_group = defaultdict(list), defaultdict(list)
    for run in placed:
        by_cell[run['cell']].append(run)
        if run['fate'] != 'infra':
            by_group[run['cell'][:3]].append(run)
    duplicates = []
    for cell, group in sorted(by_cell.items()):
        live = [r for r in group if r['fate'] == 'scored']
        if len(group) > 1:
            duplicates.append(dict(cell=list(cell), attempts=len(group),
                                   kept=live[0]['id'] if len(live) == 1 else None))
        if len(live) > 1:
            for run in live:
                run['fate'] = 'duplicate'
                run['problems'].append('another scorable attempt shares this cell')
    inconsistent = []
    for key, group in sorted(by_group.items()):
        if len({fingerprint(r['result']) for r in group}) > 1:
            inconsistent.append(list(key))
            for run in group:
                run['problems'].append('group attempts disagree on observations or prefix')
                if run['fate'] == 'scored':
                    run['fate'] = 'inconsistent'
    cells = defaultdict(dict)
    for run in placed:
        if run['fate'] == 'scored':
            cells[run['cell'][:3]][run['cell'][3]] = run
    expected = list(product(TASKS, CHECKPOINTS, REPETITIONS, ARMS))
    states = {}
    for cell in expected:
        fates = {r['fate'] for r in by_cell.get(cell, [])}
        states[cell] = 'scored' if 'scored' in fates else '+'.join(sorted(fates)) or 'absent'
    prefixes = defaultdict(set)
    for run in placed:
        if run['fate'] != 'infra':
            prefixes[run['cell'][:2]].add(fingerprint(run['result']))
    models = Counter(r['result']['model'] for r in placed)
    fates = Counter(r['fate'] for r in runs)
    coverage = dict(
        expected_cells=len(expected), scored_cells=sum(s == 'scored' for s in states.values()),
        cell_states=dict(sorted(Counter(states.values()).items())),
        unscored_cells=[[*cell, s] for cell, s in states.items() if s != 'scored'],
        complete_groups=sum(len(g) == len(ARMS) for g in cells.values()),
        scored_by_arm={arm: sum(arm in g for g in cells.values()) for arm in ARMS},
        scored_by_task={t: sum(len(g) for k, g in cells.items() if k[0] == t) for t in TASKS},
        duplicates=duplicates, inconsistent_groups=inconsistent,
        distinct_prefixes_per_checkpoint={f'{t}/{c}': n for (t, c), s in sorted(prefixes.items())
                                          if (n := len(s)) > 1},
        unplaced_attempts=len(runs) - len(placed))
    comparisons = [compare(cells, a, b) for a, b in COMPARISONS]
    warnings = []
    if coverage['scored_cells'] < len(expected):
        warnings.append(f'partial: {coverage["scored_cells"]} of {len(expected)} expected cells '
                        f'scored; see coverage.unscored_cells and success bounds')
    unscored = {arm: sum(s != 'scored' for c, s in states.items() if c[3] == arm) for arm in ARMS}
    if len(set(unscored.values())) > 1:
        warnings.append(f'unscored cells differ by arm {unscored}; differential missingness '
                        f'can bias paired contrasts')
    if fates['duplicate']:
        warnings.append(f'{fates["duplicate"]} attempts excluded as accidental arm duplicates')
    if inconsistent:
        warnings.append(f'{len(inconsistent)} groups excluded for inconsistent observations or prefix')
    if fates['misassigned'] or fates['unreadable']:
        warnings.append(f'{fates["misassigned"]} misassigned and {fates["unreadable"]} unreadable '
                        f'attempts excluded')
    if len(models) > 1:
        warnings.append(f'mixed models {dict(models)}')
    primary = comparisons[0]
    if primary['metrics']['success']['tasks'] < len(TASKS):
        warnings.append(f'primary contrast covers {primary["metrics"]["success"]["tasks"]} of '
                        f'{len(TASKS)} tasks')
    if primary['same_removal']:
        warnings.append(f'{primary["same_removal"]} primary groups evicted the same observation '
                        f'in both arms (single eligible observation) and are excluded')
    return dict(
        definitions=DEFINITIONS, limits=LIMITS, warnings=warnings, coverage=coverage,
        fates=dict(sorted(fates.items())),
        spend=dict(usd_all_attempts=r6(sum(r['result']['usd'] for r in placed)),
                   usd_by_fate={f: r6(sum(r['result']['usd'] for r in placed if r['fate'] == f))
                                for f in sorted({r['fate'] for r in placed})}),
        models=dict(models), primary=primary, comparisons=comparisons[1:],
        arms={arm: summarize_arm(arm, [r for r in placed if r['cell'][3] == arm]) for arm in ARMS},
        full_context_reuse=full_reuse(cells),
        attempts=[attempt(r) for r in runs])


def attempt(run):
    result = run['result'] if isinstance(run['result'], dict) else {}
    return dict(id=run['id'], task=result.get('task'), checkpoint=result.get('checkpoint'),
                repetition=result.get('repetition'), arm=result.get('arm'),
                status=result.get('status'), verdict=run['verdict'], fate=run['fate'],
                success=run.get('success'), problems=run['problems'])


COLUMNS = ('id', 'task', 'checkpoint', 'repetition', 'arm', 'fate', 'status', 'verdict', 'success',
           'claim', 'false_claim', 'model', 'eligible', 'removed_rank', 'removed_tokens', 'seconds',
           'fresh', 'cached', 'output', 'usd', 'calls', 'repeated_calls', 'removed_reread_target',
           'removed_reexposed', 'removed_used_unseen', 'calls_to_recover', 'highest_referenced',
           'lowest_referenced', 'highest_reexposed', 'lowest_reexposed', 'ranked_ids')


def row(run):
    out = attempt(run)
    del out['problems']
    if not run['cell']:
        return out
    result, behaved = run['result'], run.get('behavior', {})
    ranks = {o['id']: o['rank'] for o in result['observations']}
    out.update({key: result[key] for key in ('claim', 'model', 'removed_tokens', 'seconds', 'fresh',
                                             'cached', 'output', 'usd')},
               eligible=len(ranks), ranked_ids=' '.join(sorted(ranks, key=ranks.get)),
               removed_rank=ranks.get(result['removed']),
               false_claim=run['metrics']['false_claim'],
               calls=behaved.get('calls'), repeated_calls=behaved.get('repeated_calls'))
    if removed := behaved.get('removed'):
        out.update(removed_reread_target=removed['reread_target'],
                   removed_reexposed=removed['reexposed'], removed_used_unseen=removed['reused'],
                   calls_to_recover=removed['calls_to_recover'])
    if 'highest' in behaved:
        for side in ('highest', 'lowest'):
            for field in ('referenced', 'reexposed'):
                out[f'{side}_{field}'] = behaved[side][field]
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('root', type=Path, help='run root containing runs/ID/')
    parser.add_argument('--csv', type=Path, help='write compact per-attempt metrics here')
    args = parser.parse_args()
    runs = load_root(args.root)
    report = analyze(runs)
    if args.csv:
        with args.csv.open('w', newline='') as stream:
            writer = csv.DictWriter(stream, COLUMNS, lineterminator='\n')
            writer.writeheader()
            writer.writerows(map(row, runs))
    json.dump(report, sys.stdout, indent=1)
    print()


if __name__ == '__main__':
    main()
