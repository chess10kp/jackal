"""E02 follow-up: split a live Jackal repair only when removed evidence would return."""
import argparse
import concurrent.futures
import fcntl
import json
import os
import random
import re
import shutil
import tempfile
import time
from itertools import product
from pathlib import Path

import ablation as ab
from ablation_model import MODEL, Subscription, usage
from session_bench import HERE, TASKS

RANKS = ('highest', 'lowest')
ACCESS = ('cheap', 'restricted')
SEED = 64201
MIN_CHARS = 24
WITHHELD = '[line withheld]'
# rg -n with or without filename, grep context and nl -ba.
LOCATION = re.compile(r'^(?:(?:\S+?[:-])?\d+[:-]|\d+\t)')


def canonical(line):
    return ' '.join(LOCATION.sub('', line.strip(), count=1).split())


def targets(before, removed):
    """Only restrict evidence that actually disappeared from the visible tool history."""
    lost = next(o['content'] for o in before if o['id'] == removed)
    selected = {s for line in lost.splitlines() if len(s := canonical(line)) >= MIN_CHARS}
    for o in before:
        if o['id'] != removed:
            selected.difference_update(map(canonical, o['content'].splitlines()))
        selected.difference_update(map(canonical, o['args']['cmd'].splitlines()))
    return selected


def filter_output(text, evidence, restrict):
    lines = text.splitlines(keepends=True)
    hits = 0
    for i, line in enumerate(lines):
        if canonical(line) in evidence:
            hits += 1
            if restrict:
                lines[i] = WITHHELD + ('\n' if line.endswith('\n') else '')
    return (''.join(lines) if restrict and hits else text), hits


class Gate:
    """Native requests repeat the entire history. Never expose a previously hidden line again."""
    def __init__(self, count, evidence, access=None):
        self.count = count
        self.evidence = evidence
        self.access = access
        self.matches = []

    def __call__(self, request):
        if not self.evidence:
            return False
        hits = []
        calls = (m for m in request['messages'] if m['role'] == 'tool')
        for i, msg in enumerate(calls, 1 - self.count):
            if i > 0:
                msg['content'], n = filter_output(msg['content'], self.evidence, self.access == 'restricted')
                if n:
                    hits.append((i, n))
        self.matches = hits
        return self.access is None and bool(hits)


def candidate(work, result):
    try:
        return ab.patch(work)
    except ValueError:
        result['status'] = 'invalid'
        return b''


def record(dest, result, access, matches, costs, seconds, diff):
    dest.mkdir()
    (dest / 'patch.diff').write_bytes(diff)
    ab.save(dest / 'result.json', dict(result, recovery=access, matches=matches, decisions=len(costs),
                                      seconds=round(seconds, 3), **usage(costs)))


def pair(args, model, job):
    task, point, rep, rank = job
    key = f'{task}-{point}-{rep}-{rank}'
    ready = args.root / 'ready' / key
    runs = {a: args.root / 'runs' / f'{key}-{a}' for a in ACCESS}
    if not ready.exists():
        if all((path / 'result.json').exists() for path in runs.values()):
            return
        if any(path.exists() for path in runs.values()):
            raise RuntimeError(f'incomplete published pair: {key}')
        state = json.loads((args.source / 'states' / task / f'{point}.json').read_text())
        with tempfile.TemporaryDirectory(dir=args.root) as tmp:
            work = Path(tmp)
            run_pair(args, model, job, state, key, work)
            # Nothing is published until both siblings are finished. Resume a partial rename.
            (work / 'results').rename(ready)
    for access, path in runs.items():
        if not path.exists():
            (ready / access).rename(path)
    ready.rmdir()
    print('completed pair', key, flush=True)


def run_pair(args, model, job, state, key, work):
    task, point, rep, rank = job
    rng = random.Random(f'{SEED}:{key}')
    messages, removed = ab.intervention(state, rank, rng)
    before = ab.observations(state['request']['messages'])
    evidence = targets(before, removed['id'])
    shared = dict(task=task, checkpoint=point, repetition=rep, arm=rank, before=before, after=[],
                  observations=state['observations'], removed=removed['id'], removed_tokens=removed['tokens'],
                  evidence_lines=len(evidence), claim=None, status='limit')
    base = args.source / 'base' / task
    shutil.copytree(base, work / 'a', copy_function=os.link)
    shutil.copytree(base, work / 'b')
    out = work / 'results'
    out.mkdir()
    gate = Gate(len(before), evidence)
    costs = []
    started = time.monotonic()
    fork = ab.drive(args.binary, work / 'b', model, key, dict(state['request'], messages=messages),
                    state['iterations'], shared, costs, started, gate)
    elapsed = time.monotonic() - started
    # The common driver has exited. No process can now change the tree beneath the copy.
    if fork:
        try:
            shared['fork_tree'] = ab.fingerprint(work / 'b')
        except ValueError:
            shared['status'] = 'invalid'
            fork = None
    shared.update(shared_decisions=len(costs), shared_tools=len(shared['after']), shared_usd=usage(costs)['usd'])
    if not fork:
        # No condition-dependent input: these are one observation, not two independent draws.
        diff = candidate(work, shared)
        for access in ACCESS:
            record(out / access, shared, access, [], costs, elapsed, diff)
        return

    initial, remaining = fork
    order = list(ACCESS)
    rng.shuffle(order)
    shutil.copytree(work / 'b', work / 'fork')
    for i, access in enumerate(order):
        if i:
            (work / 'b').rename(work / 'finished')
            (work / 'fork').rename(work / 'b')
        if ab.fingerprint(work / 'b') != shared['fork_tree']:
            raise RuntimeError(f'workspace changed at fork: {key}')
        result = dict(shared, order=i)
        calls = costs.copy()
        view = Gate(len(before), evidence, access)
        start = time.monotonic() - elapsed
        ab.drive(args.binary, work / 'b', model, f'{key}-{access}', initial, remaining,
                 result, calls, start, view)
        seconds = time.monotonic() - start
        diff = candidate(work, result)
        record(out / access, result, access, view.matches, calls, seconds, diff)


def configure(args):
    source = json.loads((args.source / 'manifest.json').read_text())
    expected = dict(model=MODEL, driver=ab.digest(args.binary), tasks=ab.digest(HERE / 'session_tasks.json'),
                    provider=ab.digest(HERE / 'ablation_model.py'), steps=ab.STEPS, window=ab.WINDOW)
    if any(source[k] != v for k, v in expected.items()):
        raise RuntimeError('use the same driver, task definitions and model as the source investigation')
    states = {}
    for task in TASKS:
        base = ab.fingerprint(args.source / 'base' / task)
        for point in ab.POINTS:
            path = args.source / 'states' / task / f'{point}.json'
            state = json.loads(path.read_text())
            ranked = sorted(state['observations'], key=lambda o: o['rank'])
            candidates = ab.eligible(state['request']['messages'])
            if (base != state['source'] or state['model'] != MODEL or state['iterations'] != ab.STEPS
                    or len(candidates) < 2 or [o['rank'] for o in ranked] != list(range(1, len(candidates) + 1))
                    or sorted((o['id'], o['tokens']) for o in ranked) != sorted((o['id'], o['tokens']) for o in candidates)):
                raise ValueError(f'mismatched checkpoint: {task}/{point}')
            states[f'{task}/{point}'] = ab.digest(path)
    config = dict(expected, states=states, seed=SEED, reps=ab.REPS, max_calls=args.max_calls,
                  runner=ab.digest(Path(__file__)), loop=ab.digest(HERE / 'ablation.py'))
    manifest = args.root / 'manifest.json'
    if manifest.exists() and json.loads(manifest.read_text()) != config:
        raise RuntimeError('experiment configuration changed; use a fresh output directory')
    ab.save(manifest, config)
    for part in ('runs', 'ready'):
        (args.root / part).mkdir(exist_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='completed ablation capture root')
    parser.add_argument('root', type=Path, help='separate recovery run root')
    parser.add_argument('--binary', type=Path, default=HERE.parent / 'app/.jac/bin/ablation')
    parser.add_argument('--max-calls', type=int, required=True)
    parser.add_argument('--jobs', type=int, default=4)
    args = parser.parse_args()
    args.source, args.root, args.binary = args.source.resolve(), args.root.resolve(), args.binary.resolve()
    if (args.root.is_relative_to(HERE.parent) or args.root.is_relative_to(args.source)
            or args.source.is_relative_to(args.root) or args.max_calls < 1 or args.jobs < 1):
        parser.error('use a separate output directory outside the checkout and positive limits')
    os.umask(0o077)
    args.root.mkdir(parents=True, exist_ok=True)
    with (args.root / '.lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        configure(args)
        model = Subscription(args.root, args.max_calls)
        jobs = list(product(TASKS, ab.POINTS, range(ab.REPS), RANKS))
        random.Random(SEED).shuffle(jobs)
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            pending = [pool.submit(pair, args, model, job) for job in jobs]
            try:
                for future in concurrent.futures.as_completed(pending):
                    future.result()
            finally:
                for future in pending:
                    future.cancel()


if __name__ == '__main__':
    main()
