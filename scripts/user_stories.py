"""Run independent coding workflows against release binaries in disposable Git projects."""
import argparse
import concurrent.futures
import importlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import traceback

BIN = Path(__file__).resolve().parents[1] / 'app/.jac/bin'
STORIES = dict(bug='repairs', feature='repairs', interrupt='terminal', recovery='repairs',
               refactor='repairs', delegation='delegation', long_session='terminal', selective='commit')


class Story:
    def __init__(self, base, args, provider):
        self.base = base
        self.root = base / 'project'
        self.root.mkdir()
        self.binary = args.bin_dir.resolve() / 'jackal_cli'
        self.tui = args.bin_dir.resolve() / 'jackal'
        self.live = args.live
        self.provider = provider
        self.calls = []
        self.env = dict(PATH=os.environ['PATH'], HOME=str(base), LANG='C.UTF-8', TERM='xterm-256color',
                        JACKAL_MODEL='story-model' if self.live else 'mock',
                        JACKAL_AGENT_DIR=str(base / 'agent'), PI_CODING_AGENT_DIR=str(base / 'pi'),
                        JACKAL_MOCK_LOG=str(base / 'calls.jsonl'), JACKAL_MOCK_SCRIPT=str(base / 'steps.json'),
                        JACKAL_TRUST_PROJECT='0', JACKAL_MCP_NO_IMPORT='1', JACKAL_SKIP_NET_TESTS='1',
                        JACKAL_SANDBOX_ROOT=str(self.root), PYTHONDONTWRITEBYTECODE='1', GIT_CONFIG_NOSYSTEM='1')
        if self.live:
            self.env.update(OPENAI_API_KEY='local-only', PATH='/usr/bin:/bin')
        for folder in ('agent', 'pi'):
            (base / folder).mkdir()
        self.git('init', '-q', '-b', 'main')
        self.git('config', 'user.name', 'Story Runner')
        self.git('config', 'user.email', 'story@example.invalid')
        (self.root / '.git/info/exclude').write_text('.jackal/\n__pycache__/\n')

    def command(self, argv):
        if not self.live:
            return argv
        from story_model import RELAY
        cmd = ['bwrap', '--unshare-all', '--unshare-user', '--disable-userns', '--die-with-parent',
               '--ro-bind', '/usr', '/usr', '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib',
               '--symlink', 'usr/lib', '/lib64', '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp',
               '--bind', self.base, self.base, '--chdir', self.root]
        if Path(argv[0]) in (self.binary, self.tui):
            cmd += ['--ro-bind', argv[0], '/jackal', '--ro-bind', self.provider.server_address, '/provider',
                    '--', 'python3', '-I', '-c', RELAY, '/jackal', *argv[1:]]
        else:
            cmd += ['--', *argv]
        return list(map(str, cmd))

    def git(self, *args):
        return subprocess.check_output(self.command(['git', *args]), cwd=self.root, env=self.env,
                                       text=True, timeout=10).rstrip('\n')

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def seed(self):
        self.git('add', '.')
        self.git('commit', '-qm', 'Initial project', '--allow-empty')

    def run(self, prompt, steps):
        if not self.live:
            Path(self.env['JACKAL_MOCK_SCRIPT']).write_text(json.dumps(steps))
        argv = [self.binary, '--model', self.env['JACKAL_MODEL'], '--session', 'sess_123', prompt]
        proc = subprocess.run(self.command(argv), cwd=self.root, env=self.env, stdin=subprocess.DEVNULL,
                              text=True, capture_output=True, timeout=600 if self.live else 60)
        if proc.returncode:
            raise RuntimeError(f'Jackal exited {proc.returncode}: {proc.stderr[-1000:]}')
        if not self.live:
            log = Path(self.env['JACKAL_MOCK_LOG'])
            self.calls = [json.loads(line) for line in log.read_text().splitlines()]
        return proc.stdout.strip()


def run_story(name, args):
    start = time.monotonic()
    fn = getattr(importlib.import_module('story_' + STORIES[name]), name)
    with tempfile.TemporaryDirectory(prefix='jackal-story-') as folder:
        base = Path(folder) / 'sandbox'
        base.mkdir()
        if args.live:
            from story_model import decisions
            with decisions(Path(folder), args.max_calls) as server:
                try:
                    fn(Story(base, args, server))
                finally:
                    if server.errors:
                        raise RuntimeError(server.errors[0])
                if not server.model.calls:
                    raise AssertionError('no subscription inference dispatched')
        else:
            fn(Story(base, args, None))
    return time.monotonic() - start


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stories', nargs='*', help=', '.join(STORIES))
    parser.add_argument('--bin-dir', type=Path, default=BIN)
    parser.add_argument('--jobs', type=int, default=8)
    parser.add_argument('--live', action='store_true', help='use the Codex ChatGPT subscription in Linux bubblewrap')
    parser.add_argument('--max-calls', type=int, default=16, help='subscription decisions per story')
    args = parser.parse_args()
    names = list(dict.fromkeys(args.stories or STORIES))
    if not __debug__ or args.jobs < 1 or args.max_calls < 1 or not set(names) <= STORIES.keys():
        parser.error('use normal Python, positive limits and known stories: ' + ', '.join(STORIES))
    failed = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = {pool.submit(run_story, name, args): name for name in names}
        for future in concurrent.futures.as_completed(futures):
            name = futures[future]
            try:
                print(f'PASS {name} ({future.result():.2f}s)', flush=True)
            except Exception:
                failed += 1
                print(f'FAIL {name}\n{traceback.format_exc()}', flush=True)
    print(f'{len(names) - failed}/{len(names)} stories passed')
    return int(bool(failed))


if __name__ == '__main__':
    raise SystemExit(main())
