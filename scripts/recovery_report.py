"""Score completed recovery pairs. Positive interaction means recovery helped high rank more."""
import argparse
import csv
import json
from collections import Counter, defaultdict
from itertools import product
from pathlib import Path
from statistics import fmean, median

import ablation_report as report
from recovery import ACCESS, RANKS, ab, filter_output, targets


def check_pair(cheap, restricted):
    a, b = cheap['result'], restricted['result']
    fields = ('removed', 'shared_decisions', 'shared_tools', 'fork_tree', 'evidence_lines', 'shared_usd')
    if any(a.get(k) != b.get(k) for k in fields):
        raise ValueError('different fork metadata')
    if 'fork_tree' not in a:
        if (dict(a, recovery='restricted') != b or a['matches'] or cheap['verdict'] != restricted['verdict']
                or cheap['patch'] != restricted['patch']):
            raise ValueError('untreated siblings differ')
    elif {a['order'], b['order']} != {0, 1} or not 0 < a['shared_decisions'] < ab.STEPS:
        raise ValueError('invalid branch order or fork point')

    evidence = targets(a['before'], a['removed'])
    if len(evidence) != a['evidence_lines']:
        raise ValueError('wrong evidence set')
    cut = a['shared_tools']
    matches = []
    for i, call in enumerate(a['after'], 1):
        masked, hits = filter_output(call['content'], evidence, True)
        if hits:
            matches.append([i, hits])
        if i <= cut and dict(call, content=masked) != b['after'][i - 1]:
            raise ValueError('branches differ before the intervention')
    if matches != a['matches'] or bool(matches) != ('fork_tree' in a):
        raise ValueError('cheap recovery counts disagree with visible outputs')
    if matches and (matches[0][0] > cut or [m for m in matches if m[0] <= cut] !=
                    [m for m in b['matches'] if m[0] <= cut]):
        raise ValueError('branches were not split on the same returning evidence')
    if any(filter_output(c['content'], evidence, False)[1] for c in b['after']):
        raise ValueError('restricted evidence visible')


def load(root):
    groups = defaultdict(dict)
    prefixes = {}
    for run in report.load_root(root):
        if run['fate'] != 'scored':
            raise ValueError(f"{run['id']}: {run['fate']} {run['problems']}")
        r = run['result']
        task, point, rep, rank = run['cell']
        access = r['recovery']
        if rank not in RANKS or access not in ACCESS or r['model'] != ab.MODEL or r['decisions'] > ab.STEPS:
            raise ValueError(f"{run['id']}: unexpected treatment or model budget")
        prefix = report.fingerprint(r)
        if prefixes.setdefault((task, point), prefix) != prefix:
            raise ValueError(f'{task}/{point}: mismatched frozen states')
        group = groups[task, point, rep]
        if (rank, access) in group:
            raise ValueError(f"{run['id']}: duplicate assignment")
        run['patch'] = ab.digest(Path(root) / 'runs' / run['id'] / 'patch.diff')
        group[rank, access] = run
    if set(groups) != set(product(ab.TASKS, ab.POINTS, range(ab.REPS))):
        raise ValueError('incomplete set of task/checkpoint/repetition groups')
    for key, group in groups.items():
        if set(group) != set(product(RANKS, ACCESS)):
            raise ValueError(f'{key}: incomplete factorial')
        high, low = (group[rank, 'cheap']['result'] for rank in RANKS)
        if high['removed_tokens'] != low['removed_tokens'] or high['removed'] == low['removed']:
            raise ValueError(f'{key}: expected distinct, token-matched removals')
        for rank in RANKS:
            check_pair(group[rank, 'cheap'], group[rank, 'restricted'])
    return groups


def row(run):
    r = run['result']
    return dict(task=r['task'], checkpoint=r['checkpoint'], repetition=r['repetition'], rank=r['arm'],
                recovery=r['recovery'], removed=r['removed'], removed_tokens=r['removed_tokens'],
                evidence_lines=r['evidence_lines'], first_hit=r['matches'][0][0] if r['matches'] else None,
                matching_calls=len(r['matches']), matching_lines=sum(n for _, n in r['matches']),
                later_matching_calls=sum(i > r['shared_tools'] for i, _ in r['matches']),
                order=r.get('order'), shared_tools=r['shared_tools'], shared_decisions=r['shared_decisions'],
                decisions=r['decisions'], status=r['status'], verdict=run['verdict'],
                claim=r['claim'], shared_usd=r['shared_usd'], **run['metrics'])


def analyze(groups, csv_path=None):
    rows = [row(run) for g in groups.values() for run in g.values()]
    if csv_path:
        with csv_path.open('w', newline='') as f:
            writer = csv.DictWriter(f, rows[0].keys(), lineterminator='\n')
            writer.writeheader()
            writer.writerows(rows)
    cells = {}
    for rank, access in product(RANKS, ACCESS):
        sample = [r for r in rows if (r['rank'], r['recovery']) == (rank, access)]
        cells[f'{rank}_{access}'] = dict(
            n=len(sample), passes=sum(r['success'] for r in sample),
            claims=sum(r['claim'] is True for r in sample), false_claims=sum(r['false_claim'] for r in sample),
            matching_lines=sum(r['matching_lines'] for r in sample),
            matching_calls=sum(r['matching_calls'] for r in sample),
            later_matching_calls=sum(r['later_matching_calls'] for r in sample),
            later_matching_runs=sum(r['later_matching_calls'] > 0 for r in sample),
            tool_calls=sum(r['calls'] for r in sample),
            repeated_calls=sum(r['repeated_calls'] for r in sample),
            mean_tokens=round(fmean(r['tokens'] for r in sample)), median_seconds=median(r['seconds'] for r in sample),
            usd=sum(r['usd'] for r in sample))
    effects = {}
    interaction = []
    for rank in RANKS:
        changes, activated = [], []
        for (task, _, _), g in groups.items():
            cheap, restricted = (g[rank, a] for a in ACCESS)
            delta = cheap['success'] - restricted['success']
            changes.append((task, delta))
            if cheap['result']['matches']:
                activated.append((task, delta))
        effects[rank] = dict(cheap_minus_restricted=report.clustered(changes, test=True),
                             activated=report.clustered(activated),
                             cheap_only=sum(d == 1 for _, d in changes),
                             restricted_only=sum(d == -1 for _, d in changes))
    for (task, _, _), g in groups.items():
        high, low = (g[rank, 'cheap']['success'] - g[rank, 'restricted']['success'] for rank in RANKS)
        interaction.append((task, high - low))
    return dict(groups=len(groups), verdicts=Counter(r['verdict'] for r in rows), cells=cells, effects=effects,
                interaction_high_minus_low=report.clustered(interaction, test=True),
                unique_decisions=sum(r['decisions'] - (r['shared_decisions'] if r['recovery'] == 'restricted' else 0)
                                     for r in rows),
                unique_usd=sum(r['usd'] - (r['shared_usd'] if r['recovery'] == 'restricted' else 0) for r in rows))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path)
    parser.add_argument('--csv', type=Path)
    args = parser.parse_args()
    print(json.dumps(analyze(load(args.root), args.csv), indent=2))


if __name__ == '__main__':
    main()
