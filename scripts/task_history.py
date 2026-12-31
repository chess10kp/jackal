"""Local, read-only inputs to the Phase 1 task ledger. Never log these records."""
import os
import re
import sqlite3
from contextlib import closing
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path


@dataclass(repr=False)
class Request:
    repo: str
    source: str
    stream: str
    turn: int
    at: datetime
    text: str
    head: str = ''
    commits: dict[str, int] = field(default_factory=dict)


def timestamp(value):
    at = datetime.fromisoformat(value)
    if at.tzinfo is None:
        raise ValueError('ambiguous archive timestamp')
    return at.astimezone(timezone.utc)


def codex_starts(repo, until, counts):
    # This index records the starting SHA, not the repository state at later turns.
    state = Path(os.environ.get('CODEX_HOME', Path.home() / '.codex')) / 'state_5.sqlite'
    if not state.is_file():
        counts['missing_index'] += 1
        return
    with closing(sqlite3.connect(state.as_uri() + '?mode=ro', uri=True)) as db:
        rows = db.execute('''SELECT id, cwd, created_at, git_sha, first_user_message,
                            source, agent_role, agent_nickname, attached_thread_parent_id
                         FROM threads WHERE cwd = ? OR cwd LIKE ?''', (str(repo), str(repo) + '/%'))
        for key, cwd, start, sha, text, source, role, nick, parent in rows:
            if not Path(cwd).is_relative_to(repo):
                continue
            at = datetime.fromtimestamp(start, timezone.utc)
            if at >= until:
                continue
            if role or nick or parent or source not in ('cli', 'vscode') or not text:
                counts['not_interactive_start'] += 1
                continue
            yield Request(repo.name, 'codex', key, 1, at, text, sha or '')


async def sources(archive, repo):
    sessions = await archive.sessions(project=str(repo), limit=500, silent=True)
    if len(sessions) == 500:
        raise ValueError('session cap reached; partition the archive before mining')
    # Only known checkout roots: Pi's path encoding cannot disambiguate siblings.
    roots = [repo]
    if repo.name == 'jackal':
        roots.extend([repo / 'app', repo / 'agent-next/.jac-tui'])
    pi = Path.home() / '.pi/agent/sessions'
    folders = [pi / ('--' + str(d).strip('/').replace('/', '-') + '--') for d in roots]
    claude = Path.home() / '.claude/projects' / str(repo).replace('/', '-')
    return {
        'omp': {Path(row['file']) for row in sessions},
        'pi': {p for d in folders for p in d.glob('*.jsonl')},
        'jackal': set((repo / '.jackal/sessions').glob('*.jsonl')),
        'claude': set(claude.glob('*.jsonl')),
    }


async def requests(archive, repo, until, coverage):
    for source, paths in (await sources(archive, repo)).items():
        counts = coverage[source]
        for path in sorted(paths):
            preview = await archive.transcript(str(path), budget=600, silent=True, detail={
                'user': 'brief', 'assistant': 'omit', 'thinking': 'omit', 'call': 'omit', 'result': 'omit'})
            if not preview['turns']:
                counts['no_readable_turns'] += 1
                continue
            rows = await archive.messages(str(path), kinds=['user'], limit=10000, silent=True)
            if len(rows) == 10000 or len(rows) != preview['turns']:
                raise ValueError('truncated or changing user history')
            turns = []
            for i, row in enumerate(rows, 1):
                at = timestamp(row['at'])
                if turns and at < turns[-1].at:
                    raise ValueError('user events out of order')
                if at < until and row['text'].strip():
                    turns.append(Request(repo.name, source, str(path), i, at, row['text']))
            if turns:
                yield turns
    for prompt in codex_starts(repo, until, coverage['codex']):
        yield [prompt]


RECEIPT = re.compile(r'^\[[^\]\n]+ ([0-9a-f]{7,40})\] .+', re.M)
COMMIT = re.compile(r'\bgit\s+(?:-C\s+\S+\s+)?commit\b|\bcommit\.draft\(|\.commit\(')
HEAD = re.compile(r'\s*git rev-parse (?:--verify )?HEAD\s*')


def attach_receipts(turns, events, until):
    """Only pair calls completed within the same turn. Never run archived commands."""
    by_turn = {t.turn: t for t in turns}
    pending = {}
    ordinal = 0
    pristine = True
    for row in events:
        kind = row['kind']
        if kind == 'user':
            ordinal += 1
            pending.clear()
            pristine = True
        prompt = by_turn.get(ordinal)
        if not prompt:
            continue
        at = timestamp(row['at'])
        if kind == 'user':
            if at != prompt.at or row['text'] != prompt.text:
                raise ValueError('turn changed while mining')
            continue
        if at < prompt.at or at >= until or not row['callId']:
            continue
        if kind == 'call':
            args = row['args'] or {}
            tool = row['tool']
            if tool in ('bash', 'eval'):
                cmd = args.get('command' if tool == 'bash' else 'code') or ''
                if COMMIT.search(cmd):
                    pending[row['callId']] = ('commit', at)
                elif pristine and tool == 'bash' and HEAD.fullmatch(cmd):
                    pending[row['callId']] = ('head', at)
            if tool not in ('read', 'grep', 'glob', 'find', 'todo'):
                pristine = False
        elif kind == 'result' and row['callId'] in pending:
            op, start = pending.pop(row['callId'])
            if row['isError'] or at < start:
                continue
            output = row['text'] or ''
            if op == 'head':
                first = output.strip().split('\n', 1)[0]
                if re.fullmatch('[0-9a-f]{40}', first):
                    prompt.head = first
            else:
                for sha in RECEIPT.findall(output):
                    prompt.commits[sha] = int(at.timestamp())
    if ordinal < max(by_turn):
        raise ValueError('missing turns in tool history')


async def receipts(archive, turns, until):
    if turns[0].source == 'codex':
        return
    rows = await archive.messages(turns[0].stream, kinds=['user', 'call', 'result'],
                                  limit=10000, silent=True)
    if len(rows) == 10000:
        raise ValueError('tool history cap reached; refusing partial provenance')
    attach_receipts(turns, rows, until)
