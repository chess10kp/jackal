"""Grade one staged ablation batch on the compute worker. Stdlib only; run from the batch.

    python3 -I ablation_remote.py [--neojac ~/.cache/jackal-pf-084/neojac] [--no-as-limit]

Each task tree is unpacked once. Where it pins packages (jac.lock), the pristine
trusted base installs them once (`neojac install --frozen`, scratch HOME, no
secrets) and only the resulting eco/ is kept. Every case then gets a fresh copy
of that tree plus its overlay and runs `python3 -I grade.py` in a disposable
`unshare -Urnmipf` + chroot sandbox: no network, no host home or /etc, no
capabilities, read-only /usr and neojac 0.8.4 as /tool/neojac, niced, process
and file size limits, memory capped by a user cgroup scope when available and
RLIMIT_AS otherwise. Candidate output goes to logs/; stdout carries only
progress and single-line `PREFIX NONCE {json}` records. Generated trees, homes
and caches are deleted after each case and at exit.
"""
import argparse
import json
import os
import re
import resource
import shutil
import signal
import subprocess
import sys
import tarfile
import time
from pathlib import Path, PurePosixPath

PREFIX = 'JACKAL-ABLATION-GRADE/1'
NEOJAC_VERSION = 'neojac 0.8.4 '
SCRIPT = Path(__file__).resolve()
BATCH = SCRIPT.parent
LOG_KEEP = 256 * 1024
OUTPUT_BUDGET = 28000
NOTABLE = re.compile(r'error\[|error:|Error|FAILED|failed|assert|Traceback|panicked|timed out')
GiB = 1 << 30


class Infra(Exception):
    pass


def emit(nonce, **record):
    print(PREFIX, nonce, json.dumps(record, sort_keys=True), flush=True)


def clip(text, budget):
    """Leading part of text whose JSON encoding fits budget bytes."""
    while len(json.dumps(text)) > budget:
        text = text[:max(0, len(text) - max(8, (len(json.dumps(text)) - budget) // 2))]
    return text


def excerpt(path, limit=2000):
    try:
        with path.open('rb') as stream:
            stream.seek(max(0, path.stat().st_size - (1 << 20)))
            lines = stream.read().decode('utf-8', 'replace').splitlines()
    except OSError:
        return ''
    notable = list(dict.fromkeys(line.strip()[:160] for line in lines if NOTABLE.search(line)))[:6]
    tail = [line.strip()[:160] for line in lines[-4:] if line.strip()[:160] not in notable]
    return '\n'.join(notable + tail)[-limit:]


def last_line(path):
    with path.open('rb') as stream:
        stream.seek(max(0, path.stat().st_size - 4096))
        lines = stream.read().decode('utf-8', 'replace').strip().splitlines()
    return lines[-1].strip() if lines else ''


def trim(path):
    size = path.stat().st_size
    if size > LOG_KEEP:
        with path.open('rb') as stream:
            stream.seek(size - LOG_KEEP)
            data = stream.read()
        path.write_bytes(b'[earlier output trimmed]\n' + data)


def remove(path):
    def retry(function, name, _exc):
        os.chmod(os.path.dirname(name), 0o700)
        if os.path.isdir(name) and not os.path.islink(name):
            os.chmod(name, 0o700)
        function(name)
    if path.exists() or path.is_symlink():
        shutil.rmtree(path, onexc=retry)


def host_env(home, bindir):
    return {'PATH': f'{bindir}:/usr/bin:/bin', 'HOME': str(home), 'LANG': 'C.UTF-8'}


# --- inside `unshare -Urnmipf`: build the chroot, then drop every capability ---

def enter(root, ready, neojac):
    root = Path(root)

    def mount(*args):
        subprocess.run(['mount', *map(str, args)], check=True)

    def bind_ro(source, target):
        mount('--bind', source, target)
        mount('-o', 'remount,bind,ro', target)

    mount('--make-rprivate', '/')
    for name in ('usr', 'proc', 'dev/shm', 'tmp', 'etc', 'tool', 'home'):
        (root / name).mkdir(parents=True, exist_ok=True)
    (root / 'tmp').chmod(0o1777)
    for name in ('bin', 'sbin', 'lib', 'lib32', 'lib64'):
        if os.path.islink('/' + name):
            os.symlink(os.readlink('/' + name), root / name)
    bind_ro('/usr', root / 'usr')
    for name in ('alternatives', 'ld.so.cache', 'localtime'):
        source = Path('/etc', name)
        if source.exists():
            target = root / 'etc' / name
            target.mkdir() if source.is_dir() else target.touch()
            bind_ro(source.resolve(), target)
    if neojac:
        (root / 'tool/neojac').touch()
        bind_ro(neojac, root / 'tool/neojac')
    for name in ('null', 'zero', 'full', 'random', 'urandom'):
        (root / 'dev' / name).touch()
        mount('--bind', '/dev/' + name, root / 'dev' / name)
    for name, target in (('fd', '/proc/self/fd'), ('stdin', '/proc/self/fd/0'),
                         ('stdout', '/proc/self/fd/1'), ('stderr', '/proc/self/fd/2')):
        os.symlink(target, root / 'dev' / name)
    mount('-t', 'tmpfs', '-o', 'size=64m,mode=1777', 'tmpfs', root / 'dev/shm')
    mount('-t', 'proc', 'proc', root / 'proc')
    (root / 'etc/passwd').write_text('root:x:0:0::/home:/bin/sh\n')
    (root / 'etc/group').write_text('root:x:0:\n')
    (root / 'etc/hosts').write_text('127.0.0.1 localhost\n::1 localhost\n')
    ip = shutil.which('ip', path='/usr/sbin:/usr/bin:/sbin:/bin')
    if ip:
        subprocess.run([ip, 'link', 'set', 'lo', 'up'], stderr=subprocess.DEVNULL)
    Path(ready).write_text('ok\n')
    os.chroot(root)
    os.chdir('/case')
    env = {'PATH': '/tool:/usr/bin:/bin', 'HOME': '/home', 'USER': 'root', 'LANG': 'C.UTF-8', 'TMPDIR': '/tmp'}
    os.execve('/usr/bin/setpriv', ['setpriv', '--bounding-set=-all', '--inh-caps=-all', '--no-new-privs',
                                   '--', '/usr/bin/python3', '-I', 'grade.py'], env)


# --- host side ---

def memory_total():
    for line in Path('/proc/meminfo').read_text().splitlines():
        if line.startswith('MemTotal:'):
            return int(line.split()[1]) * 1024
    raise Infra('no MemTotal')


def cgroup_prefix(memory, tasks):
    cmd = ['systemd-run', '--user', '--scope', '--quiet', '--collect',
           '-p', f'MemoryMax={memory}', '-p', f'TasksMax={tasks}', '--']
    try:
        ok = subprocess.run(cmd + ['true'], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=30).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        ok = False
    return cmd if ok else None


def limiter(address_space, fsize, tasks):
    def cap(kind, value):
        hard = resource.getrlimit(kind)[1]
        value = value if hard == resource.RLIM_INFINITY else min(value, hard)
        resource.setrlimit(kind, (value, value))

    def apply():
        os.nice(10)
        cap(resource.RLIMIT_CORE, 0)
        cap(resource.RLIMIT_FSIZE, fsize)
        cap(resource.RLIMIT_NPROC, tasks)
        if address_space:
            cap(resource.RLIMIT_AS, address_space)
    return apply


def prepare(task, spec, work, logs, neojac, problem):
    tree = work / 'tasks' / task
    tree.mkdir(parents=True)
    with tarfile.open(BATCH / spec['tree']) as archive:
        archive.extractall(tree, filter='data')
    if not spec['neojac']:
        return tree
    if problem:
        raise Infra(problem)
    scope = tree / spec['scope']
    if (scope / 'jac.lock').exists():
        home = work / 'tasks' / (task + '.home')
        home.mkdir()
        log = logs / f'install-{task}.log'
        try:
            with log.open('wb') as out:
                code = subprocess.run([str(neojac), 'install', '--frozen'], cwd=scope, env=host_env(home, work / 'bin'),
                                      stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT,
                                      timeout=900).returncode
        except subprocess.TimeoutExpired:
            code = 'timeout'
        finally:
            remove(home)
            remove(scope / '.jac')
        if code != 0 or not (scope / 'eco').is_dir():
            raise Infra(f'trusted dependency install failed ({code}): {excerpt(log)}')
    return tree


def grade_case(case, spec, tree, work, logs, neojac, limits, prefix, address_space):
    cdir = work / 'cases' / case['id']
    root = cdir / 'root'
    log = logs / f"{case['id']}.log"
    try:
        root.mkdir(parents=True)
        shutil.copytree(tree, root / 'case', symlinks=True)
        if case['overlay']:
            with tarfile.open(BATCH / case['overlay']) as archive:
                archive.extractall(root / 'case', filter='data')
        for rel in case['delete']:
            path = PurePosixPath(rel)
            if path.is_absolute() or '..' in path.parts:
                raise Infra(f'unsafe deletion {rel}')
            (root / 'case' / path).unlink()
        cmd = [*prefix, 'unshare', '-Urnmipf', '--kill-child', sys.executable, '-I', str(SCRIPT), 'enter',
               str(root), str(cdir / 'ready'), str(neojac) if spec['neojac'] else '']
        start = time.monotonic()
        timed_out = False
        with log.open('wb') as out:
            proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT,
                                    start_new_session=True,
                                    preexec_fn=limiter(address_space, limits['fsize_gb'] * GiB, limits['tasks']))
            try:
                code = proc.wait(timeout=limits['timeout'])
            except subprocess.TimeoutExpired:
                timed_out = True
                os.killpg(proc.pid, signal.SIGKILL)
                code = proc.wait()
        seconds = round(time.monotonic() - start, 1)
        if not (cdir / 'ready').exists():
            return dict(verdict='infra', detail='sandbox setup failed: ' + excerpt(log), seconds=seconds, rc=code)
        detail = excerpt(log)
        if timed_out:
            return dict(verdict='fail', detail=f"timed out after {limits['timeout']}s\n{detail}", seconds=seconds, rc=code)
        if 'No space left on device' in detail:
            return dict(verdict='infra', detail='disk full: ' + detail, seconds=seconds, rc=code)
        if code == 0 and last_line(log) == f"PASS {case['task']}":
            return dict(verdict='pass', detail=f"PASS {case['task']}", seconds=seconds, rc=code)
        return dict(verdict='fail', detail=f'exit {code}\n{detail}', seconds=seconds, rc=code)
    finally:
        remove(cdir)
        if log.exists():
            trim(log)


def run(args):
    manifest = json.loads((BATCH / 'manifest.json').read_text())
    nonce, limits, tasks = manifest['nonce'], manifest['limits'], manifest['tasks']
    work, logs = BATCH / 'work', BATCH / 'logs'
    remove(work)
    (work / 'bin').mkdir(parents=True)
    logs.mkdir(exist_ok=True)
    neojac = Path(os.path.expanduser(args.neojac)).resolve()
    graded = 0
    try:
        problem, version = None, ''
        if any(spec['neojac'] for spec in tasks.values()):
            try:
                os.symlink(neojac, work / 'bin/neojac')
                version = subprocess.run([str(neojac), '--version'], env=host_env(work, work / 'bin'),
                                         capture_output=True, text=True, timeout=60).stdout.strip()
            except (OSError, subprocess.TimeoutExpired) as error:
                version = repr(error)
            if not (version + ' ').startswith(NEOJAC_VERSION):
                problem = f'{neojac} is {version!r}; grading needs 0.8.4'
        memory = min(limits['memory_gb'] * GiB, memory_total() * 3 // 4)
        prefix = cgroup_prefix(memory, limits['tasks'])
        address_space = 0 if prefix or args.no_as_limit else memory_total()
        emit(nonce, event='start', neojac=version, limit='cgroup' if prefix else 'rlimit_as' if address_space else 'none',
             memory=memory, cases=len(manifest['cases']))
        # compute keeps only a 32,000-byte output tail: records are the sole stdout, details sized to fit.
        budget = max(80, min(450, OUTPUT_BUDGET // max(1, len(manifest['cases'])) - 220))
        current, tree, failure = None, None, None
        for case in manifest['cases']:
            task = case['task']
            if task != current:
                if current:
                    remove(work / 'tasks' / current)
                current, tree, failure = task, None, None
                try:
                    tree = prepare(task, tasks[task], work, logs, neojac, problem)
                except Infra as error:
                    failure = str(error)
                except (OSError, tarfile.TarError, subprocess.SubprocessError) as error:
                    failure = f'task preparation failed: {error!r}'
            if failure:
                result = dict(verdict='infra', detail=failure, seconds=0, rc=None)
            elif shutil.disk_usage(work).free < limits['min_free_gb'] * GiB:
                result = dict(verdict='infra', detail='insufficient free disk', seconds=0, rc=None)
            else:
                try:
                    result = grade_case(case, tasks[task], tree, work, logs, neojac, limits, prefix or [], address_space)
                except (Infra, OSError, tarfile.TarError, subprocess.SubprocessError) as error:
                    result = dict(verdict='infra', detail=f'grader error: {error!r}', seconds=0, rc=None)
            result['detail'] = clip(result['detail'], budget)
            result['seconds'] = round(result['seconds'])
            emit(nonce, event='case', case=case['id'], **result)
            graded += 1
    finally:
        remove(work)
        emit(nonce, event='end', graded=graded, cases=len(manifest['cases']))


def main():
    if sys.argv[1:2] == ['enter']:
        enter(*sys.argv[2:5])
        return
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--neojac', default='~/.cache/jackal-pf-084/neojac', help='neojac 0.8.4 binary')
    parser.add_argument('--no-as-limit', action='store_true', help='without a cgroup, do not cap address space')
    run(parser.parse_args())


if __name__ == '__main__':
    main()
