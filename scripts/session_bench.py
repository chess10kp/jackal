"""Materialize history-free coding tasks and separate, single-use grading trees."""
import argparse
import json
import shutil
import subprocess
import tarfile
from io import BytesIO
from pathlib import Path, PurePosixPath

HERE = Path(__file__).resolve().parent
TASKS = json.loads((HERE / 'session_tasks.json').read_text())

TERMINAL = r'''
test "foreground shell preserves ordering and stops descendants at timeout" {
    assert run_command("printf before; printf middle >&2; printf after") == "exit=0\nbeforemiddleafter";
    output = run_command("head -c 2000000 /dev/zero | tr '\\000' x", 5);
    assert output.startswith("exit=0\nxxx") and len(output) < 2000000;
    assert "truncated" in output;
    tmp = tempfile.mkdtemp();
    marker = os.path.join(tmp, "escaped");
    try {
        result = run_command("(sleep 2; touch " + marker + ") & wait", 1);
        assert result == "ERROR: command timed out after 1s";
        run_command("sleep 2");
        assert not os.path.exists(marker);
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}
'''


def git(repo, *args, **kw):
    return subprocess.run(['git', *args], cwd=repo, check=True, stdout=subprocess.PIPE, **kw).stdout


def apply_candidate(root, scope, patch):
    # Only production files. Never accept a candidate's test runners, dependencies or links.
    paths = git(root, 'apply', '--numstat', '-z', '-', input=patch).split(b'\0')
    for record in filter(None, paths):
        path = PurePosixPath(record.split(b'\t', 2)[2].decode())
        if (not path.is_relative_to(scope) or '..' in path.parts or '.git' in path.parts
                or path.suffix not in ('.jac', '.py') or path.name.endswith('.test.jac')):
            raise ValueError(f'not a production path: {path}')
    git(root, 'apply', '--whitespace=nowarn', '-', input=patch)
    if any(p.is_symlink() for p in root.rglob('*')):
        raise ValueError('candidate introduced a symlink')


def stage(args):
    task = TASKS[args.task]
    repo = args.repos / task['repo']
    revision, scope = task['revision'], task['scope']
    base = git(repo, 'rev-parse', task.get('base', revision + '^')).decode().strip()
    root = args.dest.resolve()
    if root.is_relative_to(repo.resolve()):
        raise ValueError('choose a fresh destination outside the source repository')
    root.mkdir(parents=True)
    with tarfile.open(fileobj=BytesIO(git(repo, 'archive', base, scope))) as archive:
        archive.extractall(root, filter='data')
    if args.mode == 'prepare':
        (root / 'TASK.txt').write_text(task['task'] + '\n')
        print(args.task, base, root)
        return
    if args.mode == 'reference':
        patch = git(repo, 'diff', '--no-renames', base, revision, '--', scope + '/*.jac',
                    scope + '/*.py', ':(exclude)*.test.jac')
        apply_candidate(root, scope, patch)
    elif args.mode == 'candidate' and args.patch.stat().st_size:
        apply_candidate(root, scope, args.patch.read_bytes())
    for module in task['tests']:
        test = Path(scope) / module.replace('.jac', '.test.jac')
        (root / test).write_bytes(git(repo, 'show', f'{revision}:{test}'))
    if args.task == 'terminal':
        with (root / scope / 'agent/tools.test.jac').open('a') as stream:
            stream.write(TERMINAL)
    shutil.copyfile(HERE / 'session_checks.py', root / 'grade.py')
    (root / 'grade.json').write_text(json.dumps(dict(name=args.task, scope=scope, tests=task['tests'])))
    print(args.task, args.mode, 'run python3 grade.py in isolated', root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repos', type=Path, default=HERE.parents[1], help='parent of the three checkouts')
    sub = parser.add_subparsers(dest='mode', required=True)
    sub.add_parser('list')
    for mode in ('prepare', 'baseline', 'reference', 'candidate'):
        cmd = sub.add_parser(mode)
        cmd.add_argument('task', choices=TASKS)
        cmd.add_argument('dest', type=Path)
        if mode == 'candidate':
            cmd.add_argument('--patch', type=Path, required=True, help='production-only git diff')
    args = parser.parse_args()
    if args.mode == 'list':
        for name, task in TASKS.items():
            print(name, task['repo'], task['source'], sep='\t')
    else:
        stage(args)


if __name__ == '__main__':
    main()
