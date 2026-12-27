"""Offline historical bug tasks and a separate fixed-trajectory budget model."""
import argparse
import csv
import subprocess
import tempfile
from collections import defaultdict
from pathlib import Path

from omp_replay import handoff, replay, sidekick

HERE = Path(__file__).resolve().parent
TASKS = {
    'provider': ('b80d866', 'Support both registerProvider(config) and registerProvider(name, config). Explicit names win. Preserve model normalization, streaming settings and invalid name/OAuth rejection.'),
    'theme': ('9ee9848', 'Use ctxStatic.theme.names for getAllThemes. Ignore stale top-level names and preserve the default jackal theme for empty or absent lists.'),
    'branch': ('7bd01f9', 'Expose ctx.sessionManager from state.sessionSnapshot (entries with id/parentId, leaf_id and labels). Implement getBranch root to leaf, getLeafId, getLeafEntry and getLabel. Handle empty snapshots and cycles.'),
}


def prepare(task, directory, fixed=False):
    revision, prompt = TASKS[task]
    blob = revision + ('' if fixed else '^') + ':app/plugin_host/pi_shim.mjs'
    file = directory / 'pi_shim.mjs'
    file.write_bytes(subprocess.check_output(['git', 'show', blob], cwd=HERE))
    (directory / 'task.txt').write_text(prompt + '\n')
    return file


def grade(task, file):
    # Only execute trusted code here; a temporary directory is not a sandbox.
    subprocess.run(['node', HERE / 'replay_grade.mjs', task, file], cwd=file.parent,
                   timeout=5, check=True, capture_output=True)


def calibrate():
    for task in TASKS:
        with tempfile.TemporaryDirectory() as folder:
            directory = Path(folder)
            try:
                grade(task, prepare(task, directory))
            except subprocess.CalledProcessError as error:
                if b'AssertionError' not in error.stderr and b'TypeError' not in error.stderr and b'registerProvider requires' not in error.stderr:
                    raise
            else:
                raise ValueError(f'{task}: pre-fix passed')
            grade(task, prepare(task, directory, True))
            print(task, 'before=fail reference=pass')


def load():
    traces = defaultdict(list)
    with (HERE / 'replay_usage.csv').open() as stream:
        for name, *fields in list(csv.reader(stream))[1:]:
            fresh, cached, written, out, edited, worker, recorded = map(int, fields)
            scale = 4 if name == 'upgrade' else 8
            u = dict(input=fresh, cacheRead=cached, cacheWrite=written, output=out)
            u['cost'] = {key: u[key] * scale * weight / 1e6 for key, weight in
                         [('input', 1), ('cacheRead', .05), ('cacheWrite', 2), ('output', 5)]}
            if round(sum(u['cost'].values()) * 1e7) != recorded:
                raise ValueError('usage price mismatch')
            u['cost']['total'] = recorded / 1e7
            traces[name].append((u, bool(edited), bool(worker)))
    return traces


def sensitivity(traces):
    """Independent counterfactuals, never substituted into the fixed matrix."""
    for label, policy in [
        ('full', lambda t: handoff(t, .2, 2000, 0)),
        ('compact', lambda t: handoff(t, .2, 2000, 32000)),
        ('sidekick', lambda t: sidekick(t, .2, 500, 250, 2000)),
    ]:
        results = [policy(t) for t in traces.values()]
        lead = sum(r['lead'] for r in results)
        worker = sum(r['worker'] for r in results)
        generated = sum(r['generation'] for r in results)
        baseline = sum(u['cost']['total'] for t in traces.values() for u, _, _ in t)
        for name, ratio, extra, longer, failure in [
            ('moderate', .2, .25, .2, .1),
            ('heavy', .2, .5, .5, .3),
            ('half_price', .5, .25, .2, .1),
        ]:
            attempt = lead + ratio / .2 * (1 + extra) * (worker + longer * generated)
            accepted = (attempt + failure * baseline) / (1 - .1 * failure)
            print(f'{label} {name} equivalent batch=${accepted:.3f}')


def benchmark():
    calibrate()
    traces = load()
    if len(traces) != 7 or sum(map(len, traces.values())) != 398:
        raise ValueError('incomplete trace fixture')
    totals = defaultdict(float)
    for name, trace in traces.items():
        base = replay(trace, 'baseline', 1, 2000)['total']
        costs = {'lead': base, 'cheap': .2 * base}
        for label, result in [('full', handoff(trace, .2, 2000, 0)),
                              ('compact', handoff(trace, .2, 2000, 32000)),
                              ('same_price', handoff(trace, 1, 2000, 32000)),
                              ('sidekick', sidekick(trace, .2, 500, 250, 2000))]:
            costs[label] = result['lead'] + result['worker']
        print(name, f'six-policy proxy=${sum(costs.values()):.3f}')
        for key, value in costs.items():
            totals[key] += value
    print(f'METRIC matrix_usd={sum(totals.values()):.6f}')
    for key, value in totals.items():
        print(f'METRIC {key}_usd={value:.6f}')
    sensitivity(traces)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', nargs='?', choices=['prepare', 'grade'])
    parser.add_argument('task', nargs='?', choices=TASKS)
    parser.add_argument('directory', nargs='?', type=Path)
    args = parser.parse_args()
    if args.action:
        if not args.task or not args.directory:
            parser.error('specify task and directory')
        directory = args.directory.resolve()
        if args.action == 'prepare':
            directory.mkdir()
            prepare(args.task, directory)
        else:
            grade(args.task, directory / 'pi_shim.mjs')
    else:
        benchmark()


if __name__ == '__main__':
    main()
