#!/usr/bin/env python3
"""Run Jackal's native suites, extension contract and black-box scenarios serially."""
import argparse
import json
import math
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import traceback

from jackal_scenarios import CASES, Fixture

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'app'
BIN = APP / '.jac/bin/jackal'
COMMANDS = {
    'guards': [[sys.executable, str(ROOT / 'scripts' / f'{guard}.py')]
               for guard in ('session-lock-guard', 'no-node-in-harness', 'seal-pin-guard')],
    'extensions': [['node', 'plugin_host/check_surface.mjs']],
    'check': [['neojac', 'check']],
    'build': [['neojac', 'build', 'jackal', '-o', '.jac/bin/jackal', '--release']],
    **{name: [['neojac', 'test', name]] for name in ('agent', 'tui', 'ui')},
    **{f'e2e.{name}': [['neojac', 'test', f'e2e/{name}.jac']] for name in ('tui', 'integrations')},
}
GROUPS = {
    'all': [*COMMANDS, *CASES],
    'unit': ['agent', 'tui', 'ui'],
    'e2e': ['e2e.tui', 'e2e.integrations'],
    'surface': list(CASES),
    'pty': [name for name in CASES if name.startswith('pty.')],
}


def command(argv, env, timeout):
    print('+', *argv, flush=True)
    cwd = ROOT if argv[0] == sys.executable else APP
    proc = subprocess.Popen(argv, cwd=cwd, env=env, start_new_session=True)
    try:
        code = proc.wait(timeout=timeout)
        if code:
            raise subprocess.CalledProcessError(code, argv)
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('suites', nargs='*', help='suite or group names (default: all); see --list')
    parser.add_argument('--list', action='store_true')
    parser.add_argument('--binary', type=Path, help='test a prebuilt executable instead of building')
    parser.add_argument('--report', type=Path, help='write JSON results including individual timings')
    parser.add_argument('--budget-ms', type=float, help='fail if any measured interactive frame exceeds this')
    parser.add_argument('--timeout', type=int, default=1200, help='seconds per native command')
    args = parser.parse_args()
    if args.list:
        for group, members in GROUPS.items():
            print(group + ':', ' '.join(members))
        return 0
    if args.timeout <= 0 or (args.budget_ms is not None and not 0 < args.budget_ms < math.inf):
        parser.error('timeouts and budgets must be positive and finite')
    requested = set()
    for name in args.suites or ['all']:
        if name not in GROUPS and name not in GROUPS['all']:
            parser.error(f'unknown suite {name!r}; see --list')
        requested.update(GROUPS.get(name, [name]))
    needs_bin = requested.intersection([*CASES, *GROUPS['e2e']])
    binary = (args.binary or BIN).resolve()
    if args.binary:
        if 'build' in args.suites:
            parser.error('choose build or --binary, not both')
        requested.discard('build')
        if not binary.is_file() or not os.access(binary, os.X_OK):
            parser.error(f'not an executable file: {binary}')
    elif needs_bin:
        requested.add('build')
    if args.budget_ms and not requested.intersection(GROUPS['pty']):
        parser.error('--budget-ms requires a PTY scenario')
    results = []
    build_failed = False
    for name in GROUPS['all']:
        if name not in requested:
            continue
        print(f'\n=== {name} ===', flush=True)
        start = time.monotonic()
        samples = {}
        result = {'suite': name, 'status': 'pass', 'samples_ms': samples}
        try:
            if build_failed and name in needs_bin:
                result['status'] = 'blocked'
                result['error'] = 'build failed; refusing to use a stale executable'
            elif name in COMMANDS:
                with tempfile.TemporaryDirectory(prefix='jackal-test-') as home:
                    env = {'HOME': home, 'PATH': os.environ['PATH'], 'LANG': 'C.UTF-8',
                           'JACKAL_SKIP_NET_TESTS': '1', 'JACKAL_TUI_BIN': str(binary),
                           'JACKAL_BIN': str(binary), 'JACKAL_ROOT': str(ROOT)}
                    for argv in COMMANDS[name]:
                        command(argv, env, args.timeout)
            else:
                with Fixture(binary, samples) as fixture:
                    CASES[name](fixture)
                for label, values in samples.items():
                    print(f'{label}: n={len(values)} max={max(values):.2f} ms')
                if args.budget_ms:
                    slow = [f'{label}: {max(values):.2f} ms' for label, values in samples.items()
                            if label.startswith('input.') and max(values) > args.budget_ms]
                    if slow:
                        raise AssertionError(f'over {args.budget_ms} ms: ' + ', '.join(slow))
        except Exception as error:
            result.update(status='fail', error=str(error), notes=getattr(error, '__notes__', []))
            traceback.print_exc()
            build_failed |= name == 'build'
        result['seconds'] = round(time.monotonic() - start, 3)
        results.append(result)
        print(f"{result['status'].upper()} {name} ({result['seconds']}s)", flush=True)
    if args.budget_ms and all(r['status'] == 'pass' for r in results) and not any(
        key.startswith('input.') for r in results for key in r['samples_ms']
    ):
        parser.error('selected scenarios produced no interactive samples for --budget-ms')
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps({'binary': str(binary), 'budget_ms': args.budget_ms,
                                           'results': results}, indent=2) + '\n')
    failed = [r['suite'] for r in results if r['status'] != 'pass']
    print(f'\n{len(results)-len(failed)}/{len(results)} suites passed')
    if failed:
        print('Failed or blocked:', ', '.join(failed))
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main())
