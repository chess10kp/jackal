"""Checkout-local tool history. In OMP Python eval (Python 3.14+):
import sys; sys.path.insert(0, 'scripts')
import execution_corpus as corpus
print(await corpus.profile(archive))

Only aggregates leave profile(). Event objects contain private data; never log them.
"""
import json
import os
import sqlite3
import subprocess
from collections import Counter
from contextlib import closing
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path


@dataclass(frozen=True, slots=True, repr=False)
class Event:
    source: str
    stream: str  # separate namespace for each transcript, including child agents
    sequence: int
    turn: int
    at: str | None
    kind: str
    operation: str | None
    tool: str | None
    payload: object
    error: bool | None = None


def messages(source, stream, rows):
    turn = 0
    for seq, row in enumerate(rows):
        kind = row['kind']
        if kind == 'user':
            turn += 1
        yield Event(source, stream, seq, turn, row['at'], kind, row['callId'],
                    row['tool'], row['args'] if kind == 'call' else row['text'],
                    row['isError'] if kind == 'result' else None)


def iso(ms):
    if ms is not None:
        return datetime.fromtimestamp(ms / 1000, timezone.utc).isoformat()


def codex(stream, turns):
    # thread/read groups start/end by item, not wall-clock order.
    seq = 0
    for turn, data in enumerate(turns, 1):
        for item in data['items']:
            kind = item['type']
            start = iso(item.get('startedAtMs'))
            if kind == 'userMessage':
                yield Event('codex', stream, seq, turn, start, 'user', None, None, item['content'])
                seq += 1
            elif kind == 'commandExecution':
                args = {k: item.get(k) for k in ('command', 'cwd')}
                yield Event('codex', stream, seq, turn, start, 'call', item['id'], 'bash', args)
                seq += 1
                code = item.get('exitCode')
                if code is not None or item.get('aggregatedOutput') is not None:
                    yield Event('codex', stream, seq, turn, iso(item.get('completedAtMs')),
                                'result', item['id'], 'bash', item.get('aggregatedOutput'),
                                code != 0 if code is not None else None)
                    seq += 1
            elif kind not in ('agentMessage', 'reasoning', 'contextCompaction'):
                # Patches, delegation and web items are not shell stdout.
                yield Event('codex', stream, seq, turn, start, 'activity', item.get('id'), kind, item)
                seq += 1


def threads(repo):
    state = Path(os.environ.get('CODEX_HOME', Path.home() / '.codex')) / 'state_5.sqlite'
    if not state.exists():
        return
    with closing(sqlite3.connect(state.as_uri() + '?mode=ro', uri=True)) as db:
        ids = [key for key, cwd in db.execute('SELECT id, cwd FROM threads')
               if cwd and Path(cwd).is_relative_to(repo)]
    if not ids:
        return
    env = dict(os.environ, HTTPS_PROXY='http://127.0.0.1:1', HTTP_PROXY='http://127.0.0.1:1', NO_PROXY='')
    with subprocess.Popen(['codex', 'app-server', '-c', 'check_for_update_on_startup=false',
                           '-c', 'analytics.enabled=false'], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=env) as proc:
        def request(method, params, number):
            msg = {'method': method, 'params': params}
            if number is not None:
                msg['id'] = number
            print(json.dumps(msg), file=proc.stdin, flush=True)
            if number is not None:
                for line in proc.stdout:
                    reply = json.loads(line)
                    if reply.get('id') == number:
                        return reply['result']
                raise RuntimeError('Codex server closed during read')
        try:
            request('initialize', {'clientInfo': {'name': 'local_archive', 'version': '1'}}, 1)
            request('initialized', {}, None)
            for n, key in enumerate(ids, 2):
                data = request('thread/read', {'threadId': key, 'includeTurns': True}, n)
                yield key, data['thread']['turns']
        finally:
            proc.terminate()


async def streams(archive, repo):
    sessions = await archive.sessions(project=str(repo), limit=500, silent=True)
    calls = await archive.calls(project=str(repo), subagents=True, limit=10000, silent=True)
    if len(sessions) == 500 or len(calls) == 10000:
        raise ValueError('Archive discovery limit reached; partition by time before profiling')
    paths = {Path(s['file']) for s in sessions} | {Path(c['file']) for c in calls}
    pi = Path.home() / '.pi/agent/sessions'
    # Pi's encoding is ambiguous for hyphenated siblings; use known checkout roots.
    folders = [pi / ('--' + str(d).strip('/').replace('/', '-') + '--')
               for d in (repo, repo / 'app', repo / 'agent-next/.jac-tui')]
    groups = {'omp': paths, 'pi': {p for d in folders for p in d.rglob('*.jsonl')},
              'jackal': (repo / '.jackal/sessions').glob('*.jsonl')}
    for source, files in groups.items():
        for path in sorted(files):
            rows = await archive.messages(str(path), kinds=['user', 'call', 'result'],
                                          limit=10000, silent=True)
            if len(rows) == 10000:
                raise ValueError('Message limit reached; refusing partial history')
            yield source, messages(source, str(path), rows)
    for key, turns in threads(repo):
        yield 'codex', codex(key, turns)


def digest(value):
    from hashlib import sha256
    return sha256(json.dumps(value, sort_keys=True, ensure_ascii=True).encode()).digest()


class Corpus:
    """One pass over streams. Retain only counters, sizes and fingerprints."""

    def __init__(self):
        self.sources = {}
        self.outputs = set()
        self.operations = set()
        self.sizes = []
        self.days = set()
        self.tools = Counter()
        self.metrics = Counter()
        self.failed_in = {}
        self.error_outputs = {}

    def ingest(self, source, events, *, on_pair=None):
        from compression import zstd
        from hashlib import sha256
        stats = self.sources.setdefault(source, Counter())
        stats['streams'] += 1
        pending = {}
        failed = {}
        active = False
        for event in events:
            if event.at:
                self.days.add(event.at[:10])
            if event.kind == 'user':
                stats['user_events'] += 1
                failed.clear()
                continue
            if event.kind == 'activity':
                stats['activities'] += 1
                continue
            key = event.operation
            if event.kind == 'call':
                if key is None or key in pending:
                    stats['ambiguous'] += 1
                    continue
                # A fork can carry the same historical operation in multiple files.
                identity = digest((source, key, event.at or event.stream, event.tool, event.payload))
                duplicate = identity in self.operations
                pending[key] = (event, duplicate)
                if duplicate:
                    stats['copied_calls'] += 1
                    continue
                self.operations.add(identity)
                stats['calls'] += 1
                active = True
                continue
            if key not in pending:
                stats['orphan_results'] += 1
                continue
            call, duplicate = pending.pop(key)
            if duplicate:
                continue
            stats['paired'] += 1
            if on_pair is not None:
                on_pair(call, event)
            if event.error is None:
                stats['unknown_status'] += 1
            elif event.error:
                stats['errors'] += 1
            if isinstance(event.payload, str):
                data = event.payload.encode('utf-8', 'replace')
                size = len(data)
                stats['bytes'] += size
                self.tools[call.tool] += size
                self.sizes.append(size)
                fingerprint = sha256(data).digest()
                if not size:
                    stats['empty'] += 1
                elif fingerprint in self.outputs:
                    self.metrics['repeat_nonempty'] += 1
                else:
                    self.outputs.add(fingerprint)
                    self.metrics['unique_bytes'] += size
                    self.metrics['zstd_unique_bytes'] += len(zstd.compress(data, level=3))
            else:
                stats['missing_text'] += 1
            if call.tool != 'bash' or not isinstance(call.payload, dict):
                continue
            command = call.payload.get('command')
            if not command or event.error is None or call.turn != event.turn:
                continue
            signature = digest((source, call.payload.get('cwd'), command))
            self.metrics['shell'] += 1
            if event.error:
                self.metrics['shell_errors'] += 1
                self.failed_in.setdefault(signature, set()).add(call.stream)
                if event.payload:
                    self.error_outputs.setdefault(digest(event.payload), set()).add(call.stream)
            # Only count retries whose invocation followed a completed error.
            previous = failed.get(signature)
            if previous is not None:
                if source == 'codex':
                    ordered = (previous.at and call.at and
                               datetime.fromisoformat(previous.at) < datetime.fromisoformat(call.at))
                else:
                    ordered = previous.sequence < call.sequence
                if ordered:
                    self.metrics['retry_error' if event.error else 'retry_ok'] += 1
            if event.error:
                failed[signature] = event
            else:
                failed.pop(signature, None)
        stats['active'] += int(active)
        stats['unpaired'] += sum(not duplicate for _, duplicate in pending.values())

    def report(self):
        from math import ceil
        sizes = sorted(self.sizes)
        distribution = {p: sizes[ceil(len(sizes) * p / 100) - 1]
                        for p in (50, 90, 95, 99, 100)} if sizes else {}
        return dict(sources={k: dict(v) for k, v in self.sources.items()},
                    dates=[min(self.days), max(self.days)] if self.days else [],
                    text_results=len(sizes), bytes=sum(sizes), percentiles=distribution,
                    top_one_percent_bytes=sum(sizes[-ceil(len(sizes) / 100):]),
                    distinct_nonempty=len(self.outputs), **self.metrics,
                    failing_commands=len(self.failed_in),
                    distinct_error_outputs=len(self.error_outputs),
                    errors_in_multiple_streams=sum(len(s) > 1 for s in self.error_outputs.values()),
                    failing_in_multiple_streams=sum(len(s) > 1 for s in self.failed_in.values()),
                    tool_bytes=self.tools.most_common(6))


async def profile(archive):
    corpus = Corpus()
    async for source, events in streams(archive, Path.cwd()):
        corpus.ingest(source, events)
    return corpus.report()
