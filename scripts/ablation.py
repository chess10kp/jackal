"""Paired, live tool-memory ablations. See CONTEXT-EXPERIMENTS.md for the protocol."""
import argparse
import concurrent.futures
import fcntl
import hashlib
import json
import os
import random
import select
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import tiktoken

from ablation_model import ACTION, EXPLORE, MODEL, Subscription, schema, usage
from session_bench import HERE, TASKS

ARMS = ('full', 'highest', 'lowest', 'random', 'oldest')
POINTS = ('early', 'late')
REPS = 3
SEED = 64173
STEPS = 6
WINDOW = 256
TIME_LIMIT = 480
TOKENIZER = tiktoken.get_encoding('o200k_base')
EXPLORE_PROMPT = (
    'Read-only investigation. Choose 4 to 6 independent, useful run_command shell commands '
    'as separate strings. Examine distinct production code excerpts, interfaces, or existing '
    'tests relevant to the task. Prefer targeted source reads of 15-35 lines; each result '
    'shows the first 256 tokens. No writes. Do not repeat previous reads. No solution text.'
)
SOLVE_PROMPT = (
    'Implement the task now using Jackal run_command. Each commands entry is a complete shell '
    'command run in order from /work (sh, rg, sed, python3 and heredocs available). Batch up to '
    '4 commands per decision. You can re-read any file; outputs show up to 2048 tokens. '
    'Use Python heredocs for precise edits. Do not assume a previous command succeeded. '
    'Only return an empty commands list when submitting. Then give a concise answer and set '
    'solved=true only if you believe the complete solution is in the workspace.'
)
RULES = ('\nOffline evaluation in a scoped source snapshot. No git history, internet, installations, '
         'subagents, or compilation. Edit only production .jac or .py files, never tests. '
         'Python checks are allowed. Independent tests and neojac 0.8.4 run separately. '
         'For Jac follow the existing project layout, annotate types, remove unused imports, '
         'and use # comments. No grading files are available.')


def save(path, value):
    tmp = path.with_suffix('.tmp')
    tmp.write_text(json.dumps(value, ensure_ascii=False))
    tmp.replace(path)


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def fingerprint(directory):
    files = {}
    for path in sorted(directory.rglob('*')):
        mode = path.lstat().st_mode
        if stat.S_ISREG(mode):
            files[str(path.relative_to(directory))] = (mode, digest(path))
        elif not stat.S_ISDIR(mode):
            raise ValueError('source tree contains a link or special file')
    return hashlib.sha256(json.dumps(files).encode()).hexdigest()


class Jackal:
    """No credentials, grading tree, network, host home, or other branch is mounted."""
    def __init__(self, binary, work, readonly):
        self.cmd = ['bwrap', '--unshare-all', '--unshare-user', '--disable-userns',
                    '--new-session', '--die-with-parent',
                    '--ro-bind', '/usr/bin', '/usr/bin', '--ro-bind', '/usr/lib', '/usr/lib',
                    '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib',
                    '--symlink', 'usr/lib', '/lib64', '--proc', '/proc', '--dev', '/dev',
                    '--tmpfs', '/tmp', '--ro-bind', str(binary), '/driver',
                    '--ro-bind' if readonly else '--bind', str(work), '/work', '--chdir', '/work',
                    '--', 'prlimit', '--cpu=40', '--fsize=16777216', '--as=2147483648', '/driver']

    def __enter__(self):
        env = dict(HOME='/tmp', PATH='/usr/bin', LANG='C.UTF-8', PYTHONDONTWRITEBYTECODE='1',
                   JACKAL_SANDBOX_ROOT='/work', JACKAL_PREFLIGHT='0')
        self.proc = subprocess.Popen(self.cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     text=True, env=env)
        return self

    def exchange(self, packet):
        self.proc.stdin.write(json.dumps(packet) + '\n')
        self.proc.stdin.flush()
        if not select.select([self.proc.stdout], [], [], 75)[0]:
            raise TimeoutError('Jackal tool deadline')
        line = self.proc.stdout.readline()
        if not line:
            raise RuntimeError('Jackal driver stopped before replying')
        reply = json.loads(line)
        self.pending = 'messages' in reply
        if reply.get('event') == 'error':
            raise RuntimeError(reply['data']['message'])
        return reply

    def __exit__(self, kind, value, traceback):
        # A checkpoint stops at a pending request. End that disposable loop without
        # running any more tools or recording an extra message in the frozen state.
        try:
            end = '{\"content\":\"\"}\n' if kind is None and self.pending else None
            self.proc.communicate(end, timeout=3)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.communicate()
            if kind is None:
                raise
        if kind is None and self.proc.returncode:
            raise RuntimeError(f'Jackal driver exited {self.proc.returncode}')


def tool_packet(commands, offset):
    return {'tool_calls': [dict(id=f'o{offset+i}', type='function', function=dict(
        name='run_command', arguments=json.dumps(dict(cmd=cmd, timeout_secs=12))))
        for i, cmd in enumerate(commands, 1)]}


def observations(messages):
    calls = {}
    rows = []
    for msg in messages:
        for call in msg.get('tool_calls', []):
            calls[call['id']] = call['function']
        if msg['role'] == 'tool':
            key = msg['tool_call_id']
            fn = calls[key]
            rows.append(dict(id=key, name=fn['name'], args=json.loads(fn['arguments']), content=msg['content']))
    return rows


def project(request, offset, cap):
    """Bound only new tool outputs. Never change earlier observations on subsequent calls."""
    messages = request['messages']
    tools = [m for m in messages if m['role'] == 'tool']
    for msg in tools[offset:]:
        tokens = TOKENIZER.encode_ordinary(msg['content'])
        if len(tokens) > cap:
            msg['content'] = TOKENIZER.decode(tokens[:cap]) + '\n[truncated]'
    return request


def eligible(messages):
    # Don't evict an observation before the solver has had a chance to use it.
    last_action = max(i for i, m in enumerate(messages) if m['role'] == 'assistant')
    rows = observations(messages[:last_action])
    candidates = []
    for row in rows:
        text = row['content']
        size = len(TOKENIZER.encode_ordinary(text))
        if text.startswith('exit=0\n') and text.endswith('\n[truncated]') and size >= WINDOW:
            candidates.append(dict(id=row['id'], tokens=size))
    # Exact matching also accounts for tokenizer boundary effects at the truncation marker.
    if not candidates:
        return []
    sizes = [r['tokens'] for r in candidates]
    target = max(dict.fromkeys(sizes), key=sizes.count)
    return [r for r in candidates if r['tokens'] == target]


def rank(model, label, request, candidates):
    ids = [r['id'] for r in candidates]
    random.Random(f'{SEED}:{label}').shuffle(ids)
    prompt = ('Before continuing, rank these earlier tool outputs by how important keeping each '
              'one visible is for correctly completing this task. Most important first, all IDs '
              'exactly once. Return IDs only. Candidates: ' + ', '.join(ids))
    shape = schema(dict(order=dict(type='array', items=dict(type='string', enum=ids))))
    decision, cost = model.ask(label, request, prompt, shape)
    order = decision['order']
    if sorted(order) != sorted(ids):
        raise ValueError(f'{label}: ranking is not a permutation: {order}')
    return [dict(r, rank=order.index(r['id'])+1) for r in candidates], cost


def capture(args, model, task):
    base = args.root / 'base' / task
    if not base.exists():
        subprocess.run([sys.executable, HERE / 'session_bench.py', '--repos', args.repos,
                        'prepare', task, base], check=True)
    folder = args.root / 'states' / task
    folder.mkdir(parents=True, exist_ok=True)
    source = fingerprint(base)
    costs = []
    with Jackal(args.binary, base, True) as loop:
        raw = loop.exchange(dict(task=(base / 'TASK.txt').read_text() + RULES, iterations=8))
        visible = raw
        count = 0
        point = 0
        for turn in range(1, 7):
            label = f'{task}-investigate-{turn}'
            step, cost = model.ask(label, visible, EXPLORE_PROMPT, EXPLORE)
            costs.append(cost)
            if not 1 <= len(step['commands']) <= 6:
                raise ValueError('invalid exploration batch size')
            raw = loop.exchange(tool_packet(step['commands'], count))
            save(folder / f'request-{turn}.json', raw)
            visible = project(raw, 0, WINDOW)
            count = len(observations(visible['messages']))
            if turn < 2:
                continue
            candidates = eligible(visible['messages'])
            if len(candidates) < 2:
                continue
            name = POINTS[point]
            label = f'{task}-{name}'
            ranked, ranking_usage = rank(model, label, visible, candidates)
            save(folder / f'{name}.json', dict(request=visible, observations=ranked, source=source,
                 turn=turn, iterations=STEPS, model=MODEL, prefix_usage=usage(costs), rank_usage=ranking_usage))
            print('captured', label, 'eligible', len(ranked), 'of', count, flush=True)
            point += 1
            if point == len(POINTS):
                return
    raise RuntimeError(f'{task}: not enough matched, previously seen results for two checkpoints')


def intervention(state, arm, rng):
    candidates = state['observations']
    chosen = None
    if arm == 'highest':
        chosen = min(candidates, key=lambda r: r['rank'])
    elif arm == 'lowest':
        chosen = max(candidates, key=lambda r: r['rank'])
    elif arm == 'oldest':
        chosen = candidates[0]
    elif arm == 'random':
        chosen = rng.choice(candidates)
    elif arm != 'full':
        raise ValueError(arm)
    messages = state['request']['messages']
    if chosen:
        messages = [dict(m, content='[output evicted]') if m['role'] == 'tool' and
                    m['tool_call_id'] == chosen['id'] else m for m in messages]
    return messages, chosen


def patch(work):
    # The writable tree is gone from the sandbox before the host examines it.
    for path in (work / 'b').rglob('*'):
        mode = path.lstat().st_mode
        if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
            raise ValueError('invalid candidate filesystem')
    result = subprocess.run(['git', 'diff', '--no-index', '--no-prefix', '--no-renames',
                             '--no-ext-diff', '--no-textconv', '--', 'a', 'b'],
                            cwd=work, stdout=subprocess.PIPE)
    if result.returncode not in (0, 1):
        raise RuntimeError('could not extract patch')
    return result.stdout


def drive(binary, work, model, key, initial, steps, result, costs, started, gate=None):
    """Resume at an inference boundary. A gate can project the view or pause before dispatch."""
    count = len(result['before'])
    # A mid-repair fork also carries already-windowed results *after* the eviction.
    # Re-tokenizing their truncation markers can move the cutoff by a newline.
    frozen_tools = sum(m['role'] == 'tool' for m in initial['messages'])
    try:
        with Jackal(binary, work, False) as loop:
            request = loop.exchange(dict(messages=initial['messages'], iterations=steps))
            if request != initial:
                raise RuntimeError('restored request differs from checkpoint')
            for remaining in range(steps, 0, -1):
                pause = gate(request) if gate else False
                if gate or remaining != steps:
                    result['after'] = observations(request['messages'])[count:]
                if pause:
                    return request, remaining
                directive = (f' You have {remaining-1} more command batches before final submission.'
                             if remaining > 1 else ' No command batches remain. Submit your assessment now.')
                seconds = TIME_LIMIT - (time.monotonic() - started)
                if seconds <= 0:
                    raise TimeoutError
                step, cost = model.ask(key, request, SOLVE_PROMPT + directive, ACTION, min(180, seconds))
                costs.append(cost)
                commands = step['commands']
                if not commands:
                    final = loop.exchange(dict(content=step['answer']))
                    if final.get('answer') != step['answer']:
                        raise RuntimeError('incomplete submission')
                    result.update(status='finished', claim=step['solved'], answer=step['answer'])
                    break
                if len(commands) > 4:
                    result['status'] = 'invalid'
                    break
                if remaining == 1:
                    break
                request = loop.exchange(tool_packet(commands, count + len(result['after'])))
                if request.get('event') == 'loop_limit':
                    break
                # The native loop sends its full history on every request.
                project(request, frozen_tools, 2048)
    except (TimeoutError, subprocess.TimeoutExpired):
        result['status'] = 'timeout'
    return None


def solve(args, model, job):
    task, point, rep, arm = job
    key = f'{task}-{point}-{rep}-{arm}'
    folder = args.root / 'runs' / key
    if (folder / 'result.json').exists():
        return
    folder.mkdir(parents=True, exist_ok=True)
    state = json.loads((args.root / 'states' / task / f'{point}.json').read_text())
    messages, removed = intervention(state, arm, random.Random(f'{SEED}:{key}'))
    before = observations(state['request']['messages'])
    initial = dict(state['request'], messages=messages)
    costs = []
    result = dict(task=task, checkpoint=point, repetition=rep, arm=arm, before=before, after=[],
                  observations=state['observations'], removed=removed['id'] if removed else None,
                  removed_tokens=removed['tokens'] if removed else 0, claim=None, status='limit')
    with tempfile.TemporaryDirectory(dir=args.root) as temp:
        work = Path(temp)
        base = args.root / 'base' / task
        shutil.copytree(base, work / 'a', copy_function=os.link)
        shutil.copytree(base, work / 'b')
        started = time.monotonic()
        drive(args.binary, work / 'b', model, key, initial, state['iterations'], result, costs, started)
        result.update(seconds=round(time.monotonic()-started, 3), **usage(costs))
        try:
            candidate = patch(work)
        except ValueError:
            candidate = b''
            result['status'] = 'invalid'
        (folder / 'patch.diff').write_bytes(candidate)
    save(folder / 'result.json', result)
    print(key, result['status'], len(costs), 'requests,', len(candidate), 'patch bytes', flush=True)


def run(args):
    config = dict(driver=digest(args.binary), model=MODEL, seed=SEED, steps=STEPS, reps=REPS,
                  window=WINDOW, seconds=TIME_LIMIT, max_calls=args.max_calls,
                  tasks=digest(HERE / 'session_tasks.json'), runner=digest(Path(__file__)),
                  provider=digest(HERE / 'ablation_model.py'))
    manifest = args.root / 'manifest.json'
    if manifest.exists() and json.loads(manifest.read_text()) != config:
        raise RuntimeError('experiment configuration changed; use a fresh output directory')
    save(manifest, config)
    model = Subscription(args.root, args.max_calls)
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        if args.phase == 'capture':
            jobs = [t for t in TASKS if not (args.root / 'states' / t / 'late.json').exists()]
            worker = capture
        else:
            jobs = []
            for t in TASKS:
                source = fingerprint(args.root / 'base' / t)
                for point in POINTS:
                    state = json.loads((args.root / 'states' / t / f'{point}.json').read_text())
                    if source != state['source']:
                        raise RuntimeError('snapshot changed: ' + t)
                    jobs.extend((t, point, rep, arm) for rep in range(REPS) for arm in ARMS)
            random.Random(SEED).shuffle(jobs)
            worker = solve
        pending = [pool.submit(worker, args, model, job) for job in jobs]
        try:
            for future in concurrent.futures.as_completed(pending):
                future.result()
        finally:
            for future in pending:
                future.cancel()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['capture', 'solve'])
    parser.add_argument('root', type=Path)
    parser.add_argument('--jobs', type=int, default=4)
    parser.add_argument('--max-calls', type=int, required=True, help='cumulative subscription call ceiling')
    parser.add_argument('--binary', type=Path, default=HERE.parent / 'app/.jac/bin/ablation')
    parser.add_argument('--repos', type=Path, default=HERE.parents[1])
    args = parser.parse_args()
    args.root = args.root.resolve()
    args.binary = args.binary.resolve()
    if args.root.is_relative_to(HERE.parent) or args.max_calls < 1:
        parser.error('use an output directory outside the checkout and a positive call cap')
    os.umask(0o077)
    args.root.mkdir(parents=True, exist_ok=True)
    with (args.root / '.lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        run(args)


if __name__ == '__main__':
    main()
