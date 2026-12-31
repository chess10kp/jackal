"""Grade memory-ablation runs with the hidden session_bench graders on a remote sandbox.

ROOT/runs/ID/{result.json,patch.diff} are read; ROOT/runs/ID/grade.json gets
{verdict, detail}. Bookkeeping (controls, batch maps, compute logs) lives in
ROOT/grading/. Grading trees and tests never enter ROOT or the repository.

    stage ROOT --controls     baseline (must fail) and reference (must pass) per task
    stage ROOT [--max N]      candidates of tasks whose controls are validated
    run ROOT [stage options]  stage, review, compute build, save log, import
    import ROOT LOG...        read structured verdict lines from compute logs
    status ROOT

A batch is a fresh scratch Git root outside the repository holding one tree per
task (base + hidden tests + grade.py), one overlay per distinct candidate
production change, a manifest and ablation_remote.py. Runs that did not finish
are not graded: solver infra/invalid keep that verdict, limit/timeout fail.
Missing, rejected (test, non-production, symlink or unappliable) patches are
invalid; empty or no-op patches fail like the red baseline.
"""
import argparse
import contextlib
import hashlib
import io
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tarfile
import tempfile
from argparse import Namespace
from collections import Counter
from pathlib import Path

import ablation_remote
import session_bench as bench

HERE = Path(__file__).resolve().parent
VERDICTS = ('pass', 'fail', 'invalid', 'infra')
RECORD = re.compile(re.escape(ablation_remote.PREFIX) + r' ([0-9a-f]{32}) (\{.*\})\s*$')
REMOTE_CMD = ['python3', '-I', 'ablation_remote.py']


def load(path, default):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return default


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + '.tmp')
    temp.write_text(json.dumps(data, indent=1, sort_keys=True) + '\n')
    os.replace(temp, path)


def write_grade(run, verdict, detail):
    assert verdict in VERDICTS
    save(run / 'grade.json', dict(verdict=verdict, detail=detail))


def validated(controls, task):
    entry = controls.get(task, {})
    return entry.get('baseline', {}).get('verdict') == 'fail' and entry.get('reference', {}).get('verdict') == 'pass'


def runs(root):
    for run in sorted((root / 'runs').iterdir()):
        try:
            yield run, json.loads((run / 'result.json').read_text())
        except (FileNotFoundError, NotADirectoryError, ValueError):
            continue


def batches(root):
    for path in sorted((root / 'grading/batches').glob('*.json')):
        yield path, json.loads(path.read_text())


def screen(res):
    """Verdict decided by run status alone, else None."""
    status = res.get('status')
    if status in ('infra', 'invalid'):
        return status, f'solver run {status}; not graded'
    if status in ('limit', 'timeout'):
        return 'fail', f'solver run ended by {status}; not graded'
    if status != 'finished':
        return 'invalid', f'unknown run status {status!r}'
    return None


class Trees:
    """session_bench trees staged once per task, compared file by file."""

    def __init__(self, tmp, repos):
        self.tmp, self.repos, self.bases, self.count = tmp, repos, {}, 0

    def stage(self, task, mode, patch=None):
        self.count += 1
        dest = self.tmp / f'{self.count}'
        with contextlib.redirect_stdout(io.StringIO()):
            bench.stage(Namespace(task=task, mode=mode, dest=dest, patch=patch, repos=self.repos))
        return dest

    def base(self, task):
        if task not in self.bases:
            dest = self.stage(task, 'baseline')
            self.bases[task] = snapshot(dest)
            shutil.rmtree(dest)
        return self.bases[task]

    def overlay(self, task, mode, patch=None):
        dest = self.stage(task, mode, patch)
        try:
            base, other = self.base(task), snapshot(dest)
            changes = {key: entry for key, entry in other.items() if base.get(key, (None,))[0] != entry[0]}
            return changes, sorted(set(base) - set(other))
        finally:
            shutil.rmtree(dest)


def snapshot(root):
    """{relative path: (bytes, mode)} of the regular files under root."""
    return {path.relative_to(root).as_posix(): (path.read_bytes(), 0o755 if path.stat().st_mode & 0o100 else 0o644)
            for path in root.rglob('*') if path.is_file()}


def case_id(task, changes, deletes):
    digest = hashlib.sha256(task.encode() + b'\0')
    for key, (data, mode) in sorted(changes.items()):
        digest.update(b'M\0' + key.encode() + b'\0' + hashlib.sha256(data).digest() + mode.to_bytes(2))
    for key in deletes:
        digest.update(b'D\0' + key.encode() + b'\0')
    return 'c' + digest.hexdigest()[:20]


def pack(archive, entries):
    with tarfile.open(archive, 'w:gz') as tar:
        for name, (data, mode) in sorted(entries.items()):
            info = tarfile.TarInfo(name)
            info.size, info.mode = len(data), mode
            tar.addfile(info, io.BytesIO(data))


def stage(args):
    root = args.root.resolve()
    grading = root / 'grading'
    controls = load(grading / 'controls.json', {})
    tasks = args.tasks or list(bench.TASKS)
    pending = set()
    if not args.restage:
        for _, batch in batches(root):
            if not batch['imported']:
                pending.update(run for case in batch['cases'].values() for run in case['runs'])
    cases, local, waiting = {}, Counter(), Counter()

    def add(task, changes, deletes, run=None, control=None):
        cid = case_id(task, changes, deletes)
        if cid not in cases:
            if len(cases) >= args.max:
                local['deferred'] += 1
                return
            cases[cid] = dict(task=task, changes=changes, deletes=deletes, runs=[], controls=[])
        cases[cid]['runs' if run else 'controls'].append(run or control)

    with tempfile.TemporaryDirectory(prefix='jackal-grade-stage-') as tmp:
        trees = Trees(Path(tmp), args.repos)
        if args.controls:
            for task in tasks:
                if args.tasks or not validated(controls, task):
                    add(task, {}, [], control='baseline')
                    add(task, *trees.overlay(task, 'reference'), control='reference')
        else:
            for run, res in runs(root):
                task = res.get('task')
                if task not in bench.TASKS:
                    write_grade(run, 'invalid', f'unknown task {task!r}')
                    local['invalid'] += 1
                    continue
                grade = load(run / 'grade.json', None)
                retry = args.retry_infra and grade and grade['verdict'] == 'infra' and res.get('status') == 'finished'
                if task not in tasks or run.name in pending or (grade and not retry):
                    continue
                decided = screen(res)
                if not decided and not validated(controls, task):
                    waiting[task] += 1
                    continue
                patch = run / 'patch.diff'
                if not decided and not patch.is_file():
                    decided = 'invalid', 'missing patch.diff'
                if not decided and not patch.read_bytes().strip():
                    decided = 'fail', 'empty patch'
                if not decided:
                    try:
                        changes, deletes = trees.overlay(task, 'candidate', patch)
                    except (ValueError, subprocess.CalledProcessError) as error:
                        decided = 'invalid', f'patch rejected: {error}'
                    else:
                        if changes or deletes:
                            add(task, changes, deletes, run=run.name)
                            continue
                        decided = 'fail', 'patch makes no production change'
                write_grade(run, *decided)
                local[decided[0]] += 1
        for task, count in sorted(waiting.items()):
            print(f'{task}: {count} runs wait for validated controls (stage --controls, then import)')
        if local:
            print('decided locally:', dict(local))
        if not cases:
            print('nothing to stage')
            return None
        return write_batch(args, root, trees, cases)


def write_batch(args, root, trees, cases):
    parent = args.scratch.resolve()
    if parent.is_relative_to(args.repos.resolve()) or parent.is_relative_to(root):
        raise SystemExit(f'scratch {parent} must be outside the repositories and ROOT')
    batch = Path(tempfile.mkdtemp(prefix='jackal-grade-', dir=parent))
    (batch / 'trees').mkdir()
    (batch / 'cases').mkdir()
    nonce = secrets.token_hex(16)
    ordered = sorted(cases.items(), key=lambda item: (item[1]['task'], item[0]))
    tasks = {}
    for task in dict.fromkeys(case['task'] for _, case in ordered):
        pack(batch / f'trees/{task}.tar.gz', trees.base(task))
        spec = bench.TASKS[task]
        tasks[task] = dict(tree=f'trees/{task}.tar.gz', scope=spec['scope'], neojac=bool(spec['tests']))
    entries = []
    for cid, case in ordered:
        overlay = None
        if case['changes']:
            overlay = f'cases/{cid}.tar.gz'
            pack(batch / overlay, case['changes'])
        entries.append(dict(id=cid, task=case['task'], overlay=overlay, delete=case['deletes']))
    limits = dict(timeout=args.timeout, memory_gb=args.memory_gb, tasks=4096, fsize_gb=4, min_free_gb=args.min_free_gb)
    (batch / 'manifest.json').write_text(json.dumps(dict(format=1, nonce=nonce, limits=limits, tasks=tasks,
                                                         cases=entries), indent=1))
    shutil.copyfile(HERE / 'ablation_remote.py', batch / 'ablation_remote.py')
    subprocess.run(['git', 'init', '-q', str(batch)], check=True)
    record = dict(dir=str(batch), nonce=nonce, imported=False, logs=[],
                  cases={cid: dict(task=case['task'], runs=case['runs'], controls=case['controls'])
                         for cid, case in ordered})
    save(root / 'grading/batches' / f'{batch.name}.json', record)
    runs_count = sum(len(case['runs']) for case in cases.values())
    print(f'staged {batch.name}: {len(cases)} cases, {runs_count} runs, tasks {", ".join(tasks)}')
    print(f'  review: git -C {batch} ls-files --cached --others --exclude-standard')
    print(f'  submit: cd {batch} && compute --worker {args.worker} build -- {" ".join(REMOTE_CMD)} 2>&1 | tee {batch}.log')
    print(f'  import: python3 {Path(__file__).resolve()} import {root} {batch}.log')
    return batch.name


def import_logs(root, logs):
    """Apply verdict records. Unparsable or conflicting records never pass. Returns completed batch names."""
    known = {batch['nonce']: (path, batch) for path, batch in batches(root)}
    reports, ended, problems = {}, set(), Counter()
    for log in logs:
        for line in Path(log).read_text(errors='replace').splitlines():
            if ablation_remote.PREFIX not in line:
                continue
            match = RECORD.search(line.replace('\r', ''))
            try:
                record = json.loads(match[2])
            except (TypeError, ValueError):
                record = None
            if not isinstance(record, dict) or match[1] not in known:
                problems['unparsable or unknown-batch record'] += 1
                continue
            nonce = match[1]
            if record.get('event') == 'end':
                if record.get('graded') == record.get('cases') == len(known[nonce][1]['cases']):
                    ended.add(nonce)
                continue
            if record.get('event') != 'case':
                continue
            cid, verdict, detail = record.get('case'), record.get('verdict'), record.get('detail')
            if cid not in known[nonce][1]['cases'] or verdict not in VERDICTS or not isinstance(detail, str):
                problems['malformed case record'] += 1
                continue
            reports.setdefault((nonce, cid), set()).add((verdict, detail))
    controls_path = root / 'grading/controls.json'
    controls = load(controls_path, {})
    counts, completed = Counter(), []
    for (nonce, cid), found in sorted(reports.items()):
        verdicts = {verdict for verdict, _ in found}
        if len(verdicts) > 1:
            verdict, detail = 'infra', f'conflicting grader reports {sorted(verdicts)}'
        else:
            verdict, detail = sorted(found)[0]
        case = known[nonce][1]['cases'][cid]
        for run in case['runs']:
            write_grade(root / 'runs' / run, verdict, f'case {cid}: {detail}')
            counts[verdict] += 1
        for control in case['controls']:
            controls.setdefault(case['task'], {})[control] = dict(verdict=verdict, detail=f'case {cid}: {detail}')
    save(controls_path, controls)
    for nonce, (path, batch) in known.items():
        seen = sum((nonce, cid) in reports for cid in batch['cases'])
        if not seen:
            continue
        batch['logs'] = sorted(set(batch['logs']) | {str(Path(log).resolve()) for log in logs})
        if nonce in ended and seen == len(batch['cases']):
            batch['imported'] = True
            completed.append(path.stem)
        else:
            print(f'{path.stem}: {seen}/{len(batch["cases"])} cases reported, incomplete; '
                  'ungraded runs need stage --restage')
        save(path, batch)
    print('run verdicts imported:', dict(counts) or 'none')
    for problem, count in problems.items():
        print(f'ignored {count} {problem}')
    report_controls(controls)
    return completed


def report_controls(controls):
    for task in bench.TASKS:
        entry = controls.get(task)
        if entry:
            state = 'validated' if validated(controls, task) else 'NOT VALID'
            print(f'control {task}: baseline {entry.get("baseline", {}).get("verdict", "-")}, '
                  f'reference {entry.get("reference", {}).get("verdict", "-")} -> {state}')


def run_batches(args):
    root = args.root.resolve()
    for _ in range(args.batches):
        name = args.batch or stage(args)
        if not name:
            return
        batch = Path(load(root / 'grading/batches' / f'{name}.json', None)['dir'])
        listed = subprocess.run(['git', 'ls-files', '--cached', '--others', '--exclude-standard'], cwd=batch,
                                check=True, capture_output=True, text=True).stdout.split()
        unexpected = [path for path in listed if not re.fullmatch(r'(trees|cases)/[\w.-]+\.tar\.gz|manifest\.json|'
                                                                  r'ablation_remote\.py', path)]
        if unexpected:
            raise SystemExit(f'unexpected upload files: {unexpected}')
        size = sum((batch / path).stat().st_size for path in listed)
        print(f'uploading {len(listed)} files, {size / 1e6:.1f} MB')
        command = ['compute', '--worker', args.worker, 'build', '--', *REMOTE_CMD]
        subprocess.run(['compute', '--dry-run', '--worker', args.worker, 'build', '--', *REMOTE_CMD], cwd=batch,
                       check=True)
        log = root / 'grading/logs' / f'{name}.log'
        log.parent.mkdir(parents=True, exist_ok=True)
        with log.open('a') as out, subprocess.Popen(command, cwd=batch, stdout=subprocess.PIPE,
                                                    stderr=subprocess.STDOUT, text=True, errors='replace') as proc:
            for line in proc.stdout:
                sys.stdout.write(line)
                out.write(line)
        completed = import_logs(root, [log])
        if proc.returncode or name not in completed:
            raise SystemExit(f'{name}: compute exit {proc.returncode}; log {log}')
        shutil.rmtree(batch)
        if args.batch:
            return


def status(args):
    root = args.root.resolve()
    report_controls(load(root / 'grading/controls.json', {}))
    table, ungraded = Counter(), Counter()
    for run, res in runs(root):
        grade = load(run / 'grade.json', None)
        key = res.get('task'), res.get('arm')
        if grade:
            table[key + (grade['verdict'],)] += 1
        else:
            ungraded[key] += 1
    for (task, arm, verdict), count in sorted(table.items(), key=str):
        print(f'{task}\t{arm}\t{verdict}\t{count}')
    for (task, arm), count in sorted(ungraded.items(), key=str):
        print(f'{task}\t{arm}\tungraded\t{count}')
    for path, batch in batches(root):
        if not batch['imported']:
            print(f'pending batch {path.stem}: {len(batch["cases"])} cases at {batch["dir"]}')


def batch_size(text):
    value = int(text)
    if not 1 <= value <= 60:
        raise argparse.ArgumentTypeError('1..60: every verdict line must fit the 32,000-byte compute output tail')
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--repos', type=Path, default=HERE.parents[1], help='parent of the three checkouts')
    sub = parser.add_subparsers(dest='command', required=True)
    staging = argparse.ArgumentParser(add_help=False)
    staging.add_argument('root', type=Path)
    staging.add_argument('--controls', action='store_true', help='stage baseline/reference controls instead')
    staging.add_argument('--tasks', nargs='+', choices=bench.TASKS)
    staging.add_argument('--max', type=batch_size, default=30, help='distinct cases per batch, at most 60 '
                         '(compute keeps a 32,000-byte output tail)')
    staging.add_argument('--restage', action='store_true', help='ignore batches never fully imported')
    staging.add_argument('--retry-infra', action='store_true', help='regrade finished runs graded infra')
    staging.add_argument('--scratch', type=Path, default=Path('/var/tmp'), help='parent of the batch directory')
    staging.add_argument('--timeout', type=int, default=1500, help='seconds per case')
    staging.add_argument('--memory-gb', type=int, default=8)
    staging.add_argument('--min-free-gb', type=float, default=1)
    staging.add_argument('--worker', default='neojac-codex')
    sub.add_parser('stage', parents=[staging])
    runner = sub.add_parser('run', parents=[staging])
    runner.add_argument('--batches', type=int, default=1, help='stage/run/import rounds')
    runner.add_argument('--batch', help='run an already staged batch instead')
    importer = sub.add_parser('import')
    importer.add_argument('root', type=Path)
    importer.add_argument('logs', nargs='+', type=Path)
    sub.add_parser('status').add_argument('root', type=Path)
    args = parser.parse_args()
    if args.command == 'stage':
        stage(args)
    elif args.command == 'run':
        run_batches(args)
    elif args.command == 'import':
        import_logs(args.root.resolve(), args.logs)
    else:
        status(args)


if __name__ == '__main__':
    main()
