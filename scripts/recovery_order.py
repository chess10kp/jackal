"""Post-hoc order check on first-batch recovery forks whose workspace stayed unchanged."""
import argparse
import concurrent.futures
import csv
import fcntl
import json
import os
import random
import shutil
import tempfile
import time
from collections import Counter
from pathlib import Path

import ablation_report as report
import recovery as trial
import recovery_report as score
from recovery import ACCESS, RANKS, ab


def batch(rows, offset):
    packet = ab.tool_packet([r['args']['cmd'] for r in rows], offset)
    return [dict(role='assistant', content='', **packet),
            *(dict(role='tool', tool_call_id=r['id'], content=r['content']) for r in rows)]


def eligible(root, source):
    manifest = json.loads((root / 'manifest.json').read_text())
    states = {}
    for task in ab.TASKS:
        tree = ab.fingerprint(source / 'base' / task)
        for point in ab.POINTS:
            path = source / 'states' / task / f'{point}.json'
            state = json.loads(path.read_text())
            if tree != state['source'] or ab.digest(path) != manifest['states'][f'{task}/{point}']:
                raise ValueError('changed source or checkpoint')
            # Verify that reconstructing one batch preserves the exact serialized native format.
            messages = state['request']['messages']
            before = ab.observations(messages)
            offset = 0
            for i, msg in enumerate(messages):
                if msg['role'] == 'assistant':
                    n = len(msg['tool_calls'])
                    if json.dumps(batch(before[offset:offset+n], offset)) != json.dumps(messages[i:i+n+1]):
                        raise ValueError('native request format changed')
                    offset += n
            states[task, point] = state
    for (task, point, rep), group in score.load(root).items():
        state = states[task, point]
        for rank in RANKS:
            pair = {a: group[rank, a] for a in ACCESS}
            r = pair['cheap']['result']
            if r['shared_decisions'] == 1 and r.get('fork_tree') == state['source']:
                yield f'{task}-{point}-{rep}-{rank}', state, pair


def reverse(args, model, job):
    key, state, pair = job
    r = pair['cheap']['result']
    messages, removed = ab.intervention(state, r['arm'], None)
    if r['removed'] != removed['id'] or r['before'] != ab.observations(messages=state['request']['messages']):
        raise ValueError('different eviction prefix')
    shared = r['after'][:r['shared_tools']]
    initial = dict(state['request'], messages=messages + batch(shared, len(r['before'])))
    evidence = trial.targets(r['before'], r['removed'])
    base = args.source / 'base' / r['task']
    for access in sorted(ACCESS, key=lambda a: -pair[a]['result']['order']):
        name = f'{key}-{access}'
        folder = args.root / 'order' / 'runs' / name
        if (folder / 'result.json').exists():
            continue
        result = {k: r[k] for k in ('task', 'checkpoint', 'repetition', 'arm', 'before', 'observations',
                                     'removed', 'removed_tokens', 'evidence_lines', 'fork_tree',
                                     'shared_decisions', 'shared_tools')}
        result.update(order=1 - pair[access]['result']['order'], status='limit', claim=None, after=[])
        view = trial.Gate(len(r['before']), evidence, access)
        with tempfile.TemporaryDirectory(dir=args.root / 'order') as tmp:
            work = Path(tmp)
            shutil.copytree(base, work / 'a', copy_function=os.link)
            shutil.copytree(base, work / 'b')
            if ab.fingerprint(work / 'b') != r['fork_tree']:
                raise ValueError('cannot restore mid-edit fork')
            costs = []
            start = time.monotonic()
            ab.drive(args.binary, work / 'b', model, 'order-' + name, initial, state['iterations'] - 1,
                     result, costs, start, view)
            seconds = time.monotonic() - start
            diff = trial.candidate(work, result)
            trial.record(work / 'output', result, access, view.matches, costs, seconds, diff)
            (work / 'output').rename(folder)
    print('reversed pair', key, flush=True)


def summarize(args, jobs):
    rows = []
    for key, _, pair in jobs:
        replay = {a: report.load(args.root / 'order' / 'runs' / f'{key}-{a}') for a in ACCESS}
        alignment = 'untruncated'
        for a, run in replay.items():
            if run['fate'] != 'scored':
                raise ValueError(f"{run['id']}: {run['fate']}")
            old, new = pair[a]['result'], run['result']
            cut = old['shared_tools']
            if (old['order'] == new['order'] or old['fork_tree'] != new['fork_tree'] or
                    old['removed'] != new['removed'] or old['before'] != new['before'] or
                    cut != new['shared_tools'] or new['recovery'] != a):
                raise ValueError(f'{key}: changed fork or order not reversed')
            if old['after'][:cut] != new['after'][:cut]:
                alignment = 'mismatch'
            elif alignment == 'untruncated' and any(c['content'].endswith('[truncated]') for c in old['after'][:cut]):
                alignment = 'truncated'
        score.check_pair(replay['cheap'], replay['restricted'])
        r = pair['cheap']['result']
        rows.append(dict(task=r['task'], checkpoint=r['checkpoint'], repetition=r['repetition'], rank=r['arm'],
                         alignment=alignment,
                         original_first=ACCESS[r['order']], original_cheap=pair['cheap']['success'],
                         original_restricted=pair['restricted']['success'],
                         reversed_cheap=replay['cheap']['success'], reversed_restricted=replay['restricted']['success'],
                         decisions=sum(x['result']['decisions'] for x in replay.values()),
                         usd=sum(x['result']['usd'] for x in replay.values())))
    with args.csv.open('w', newline='') as f:
        writer = csv.DictWriter(f, rows[0].keys(), lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)
    print('reversed decisions', sum(r['decisions'] for r in rows), 'USD equivalent', sum(r['usd'] for r in rows))
    print('prefix alignment:', dict(Counter(r['alignment'] for r in rows)))
    # Only untouched windows can establish exact first-prompt agreement from the saved histories.
    for rank in RANKS:
        sample = [r for r in rows if r['rank'] == rank and r['alignment'] == 'untruncated']
        for phase in ('original', 'reversed'):
            counts = Counter((r[phase + '_cheap'], r[phase + '_restricted']) for r in sample)
            print(rank, phase, 'passes (cheap, restricted):', dict(counts))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('root', type=Path, help='completed primary recovery experiment')
    parser.add_argument('--binary', type=Path, default=ab.HERE.parent / 'app/.jac/bin/ablation')
    parser.add_argument('--max-calls', type=int, required=True, help='same cumulative ceiling as primary')
    parser.add_argument('--jobs', type=int, default=4)
    parser.add_argument('--csv', type=Path, help='report only, after grading ROOT/order')
    args = parser.parse_args()
    args.source, args.root, args.binary = args.source.resolve(), args.root.resolve(), args.binary.resolve()
    os.umask(0o077)
    with (args.root / '.lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        jobs = list(eligible(args.root, args.source))
        if not jobs:
            raise SystemExit('no first-batch forks with unchanged trees')
        if args.csv:
            summarize(args, jobs)
            return
        trial.configure(args)
        dest = args.root / 'order'
        (dest / 'runs').mkdir(parents=True, exist_ok=True)
        manifest = dest / 'manifest.json'
        config = dict(parent=ab.digest(args.root / 'manifest.json'), runner=ab.digest(Path(__file__)),
                      pairs=[key for key, _, _ in jobs])
        if manifest.exists() and json.loads(manifest.read_text()) != config:
            raise RuntimeError('changed ordering experiment')
        ab.save(manifest, config)
        model = trial.Subscription(args.root, args.max_calls)
        random.Random(trial.SEED + 1).shuffle(jobs)
        print('reversing', len(jobs), 'pairs; remaining calls:', model.max_calls - model.calls, flush=True)
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            pending = [pool.submit(reverse, args, model, job) for job in jobs]
            try:
                for future in concurrent.futures.as_completed(pending):
                    future.result()
            finally:
                for future in pending:
                    future.cancel()


if __name__ == '__main__':
    main()
