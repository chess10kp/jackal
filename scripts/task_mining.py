"""Phase 1. Run `await task_mining.run(archive, output)` in OMP Python eval.

Public output is allowlisted. Locators, Git objects and the ID key stay outside
all checkouts. A static candidate is not a validated repair or a live-trial task.
"""
import csv
import hashlib
import hmac
import json
import re
import secrets
import tempfile
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path

from session_bench import HERE, TASKS
from task_evidence import History
from task_history import Request, receipts, requests, timestamp

SEED = 64173
CUTOFF = '2026-12-31T23:30:00Z'
REPOS = ('jackal', 'jaseci', 'neojac')
CUE = re.compile(r'''\b(?:fix(?:es|ing)?|repair(?:s|ing)?|bugs?|regress(?:ed|ions?)|crash(?:es|ing|ed)?|
    errors?|erroring|fail(?:s|ed|ures?|ing)?|broken|broke|breaks?|hang(?:s|ing)?|freez(?:es?|ing)|
    frozen|stuck|incorrect(?:ly)?|wrong|segfault(?:s|ed)?|panic(?:s|ked)?|timed?\s*out|flaky|missing|
    unexpected(?:ly)?|does(?:n['’]?t|\s+not)\s+(?:work|run|start|show|load)|
    not\s+(?:work(?:ing)?|showing|loading|responding)|traceback|exception|[a-z]\d{4})\b|/issues/\d+''', re.I | re.X)
ANCHOR = re.compile(r'''\.(?:jac|py|js|ts|jsx|tsx|zig|toml|rs|c|cc|cpp|mjs|sh|yml|yaml|json|css|md)\b|
    (?:/issues/|\bissue\s*\#?)\d{3,6}\b|\b[a-z]\d{4}\b|\b(?:test(?:s|ing)?|pytest|unittest|assert(?:ionerror)?|
    reproduc(?:er|e|ible)|expected|actual|traceback|exception|stack\s*trace|segfault|SIGSEGV|SIGABRT|
    exit\s+(?:code\s*)?\d+|error\s*:)\b|\b[a-z][a-z0-9_]*_[a-z0-9_]+\b|
    \b(?:jac|neojac|jackal|npm|bun|node|cargo|python3?)\s+(?:check|test|build|run|install|start|serve|compile)\b''', re.I | re.X)
AUTOMATION = re.compile(r'''^(?:skill\s+name|ralph[\s-]loop|you\s+(?:are|own|have\s+been|will)\b|
    watch\s+|update\s+open\s+github|triage\b|rework\s+github|mechanically\s+update|system\s+reminder|
    monitor\b|audit\b|read[\s-]+only|research\s+only|adversarial\b|short\s+answer\s+on|task:|repo:|
    research\s+task|code\s+edit\s+task|subagent\b)|\b(?:parent\s+agent|assigned\s+to\s+you|
    your\s+(?:role|task)\b|parallel\s+agents?|do\s+not\s+(?:edit|commit|modify|push)|your\s+scope|
    return\s+only|other\s+agents\s+(?:are|may)|task\s+assignment|files?\s+you\s+own)\b''', re.I | re.X)
REVIEW = re.compile(r'\b(?:prs?\b|pr[\s:]*#?\d+|pull\s+request|review|rebase|monitor|watch|triage)\b|/pull/\d+', re.I)
ISSUE = re.compile(r'(?:/issues/|\bissue\s*#?|#)(\d{3,6})\b', re.I)


def automatic(text):
    return bool(AUTOMATION.search(re.sub('^[^a-zA-Z0-9]+', '', text)[:700]))


def development(turns):
    # Do not publish a list of private session identifiers. Exclude whole windows
    # around the Jackal anecdotes and Rune development, not just quoted turns.
    for t in turns:
        day = t.at.date().isoformat()
        if t.source == 'omp' and t.repo == 'jackal' and '2026-12-26' <= day <= '2026-12-31':
            return True
        if t.repo == 'jaseci':
            if t.source == 'omp' and '2026-12-23' <= day <= '2026-12-26':
                return True
            if '8813' in ISSUE.findall(t.text) or ('jac --version' in t.text and day.startswith('2026-09')):
                return True
    return False


@dataclass(repr=False)
class Lead:
    prompt: Request
    screen: str
    issue: str = ''
    facts: dict = field(default_factory=dict)
    evidence: str = 'not_screened_in'
    family: str = ''
    split: str = 'excluded'
    selected: bool = False

    @property
    def normalized(self):
        return ' '.join(self.prompt.text.lower().split())

    @property
    def identity(self):
        p = self.prompt
        return json.dumps([p.repo, p.source, Path(p.stream).name, p.turn, p.at.isoformat()])


def screen(turns):
    dev = development(turns)
    delegated = automatic(turns[0].text)
    leads = []
    for p in turns:
        if not CUE.search(p.text):
            continue
        issues = set(ISSUE.findall(p.text))
        if dev:
            reason = 'development'
        elif delegated or automatic(p.text):
            reason = 'automation'
        elif REVIEW.search(p.text):
            reason = 'review_or_maintenance'
        elif len(issues) > 1:
            reason = 'multiple_tickets'
        elif not ANCHOR.search(p.text):
            reason = 'no_technical_anchor'
        else:
            reason = 'inspect'
        leads.append(Lead(p, reason, next(iter(issues)) if len(issues) == 1 else ''))
    return leads


def opaque(key, text):
    return hmac.digest(key, text.encode(), 'sha256').hex()[:24]


def draw(label):
    return hashlib.sha256(f'{SEED}:{label}'.encode()).digest()


def families(leads):
    """Transitive grouping; never split a session, ticket, repeated prompt or fix."""
    parents = list(range(len(leads)))
    def root(i):
        while i != parents[i]:
            parents[i] = parents[parents[i]]
            i = parents[i]
        return i
    seen = {}
    shingles = defaultdict(list)
    for i, lead in enumerate(leads):
        p = lead.prompt
        keys = [('stream', p.repo, p.source, p.stream)]
        if lead.issue:
            keys.append(('issue', p.repo, lead.issue))
        if lead.facts.get('reference'):
            keys.append(('fix', lead.facts['reference']))
        words = lead.normalized.split()
        if len(words) >= 5 or lead.screen == 'inspect':
            keys.append(('text', lead.normalized))
        for key in keys:
            parents[root(i)] = root(seen.setdefault(key, i))
        # Repeated long handoffs often differ only in the leading/trailing instruction.
        if len(words) >= 20:
            grams = frozenset(zip(words, words[1:], words[2:], words[3:]))
            for j, other in shingles[p.repo]:
                if 5 * min(len(grams), len(other)) >= 4 * max(len(grams), len(other)):
                    common = len(grams & other)
                    if 5 * common >= 4 * (len(grams) + len(other) - common):
                        parents[root(i)] = root(j)
            shingles[p.repo].append((i, grams))
    grouped = defaultdict(list)
    for i, lead in enumerate(leads):
        grouped[root(i)].append(lead)
    return list(grouped.values())


def partition(leads, key):
    # Reserve even incomplete families for curation without inspecting holdout
    # labels. Only a static candidate can represent a family for the replay audit.
    strata = defaultdict(list)
    for group in families(leads):
        anchor = min(t.identity for t in group)
        family = opaque(key, 'family:' + anchor)
        contaminated = any('development' in (t.screen, t.evidence) for t in group)
        for t in group:
            t.family = family
            if contaminated:
                t.screen = 'development'
        if not any(t.screen == 'inspect' for t in group):
            continue
        pool = [t for t in group if t.evidence == 'audit_candidate']
        if pool:
            min(pool, key=lambda t: draw(t.identity)).selected = True
        strata[bool(pool)].append((draw('split:' + anchor), group))
    for groups in strata.values():
        groups.sort(key=lambda item: item[0])
        calibration = max(1, round(len(groups) / 5))
        for i, (_, group) in enumerate(groups):
            for t in group:
                t.split = 'calibration' if i < calibration else 'sealed'


def public_row(lead, key):
    # No prompt hashes, filenames, subject lines, SHAs, timestamps or tool data.
    facts = lead.facts
    return dict(id=opaque(key, 'task:' + lead.identity), family=lead.family, repo=lead.prompt.repo,
                screen=lead.screen, base=facts.get('base_source', ''), reference=facts.get('reference_source', ''),
                evidence=lead.evidence, reserve=lead.split, selected=int(lead.selected))


def private_row(lead, row):
    p = lead.prompt
    return dict(**row, source=p.source, stream=p.stream, turn=p.turn, at=p.at.isoformat(),
                prompt_sha256=hashlib.sha256(p.text.encode()).hexdigest(), facts=lead.facts)


def checksum(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def publish(leads, coverage, output, private, key, until):
    partition(leads, key)
    rows = sorted(((public_row(t, key), t) for t in leads), key=lambda pair: pair[0]['id'])
    if not rows or len({r['id'] for r, t in rows}) != len(rows):
        raise ValueError('empty ledger or duplicate task identity')
    output.mkdir(parents=True, exist_ok=False)
    private.mkdir(mode=0o700, exist_ok=False)
    (private / 'id.key').write_bytes(key)
    ledger = output / 'ledger.csv'
    with ledger.open('x', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=rows[0][0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(r for r, t in rows)
    splits = {}
    for split in ('excluded', 'calibration', 'sealed'):
        group = [(r, t) for r, t in rows if r['reserve'] == split]
        path = private / (split + '.jsonl')
        with path.open('x') as f:
            for r, t in group:
                f.write(json.dumps(private_row(t, r), sort_keys=True) + '\n')
        splits[split] = dict(families=len({t.family for r, t in group}), rows=len(group),
                             selected=[r['id'] for r, t in group if t.selected],
                             private_sha256=checksum(path))
    report = dict(version=1, cutoff_exclusive=until.isoformat(), seed=SEED, coverage=coverage,
                  ledger_sha256=checksum(ledger), splits=splits,
                  screen=Counter(t.screen for t in leads),
                  evidence=Counter(t.evidence for t in leads if t.screen == 'inspect'),
                  distinct_screened_texts=len({(t.prompt.repo, t.normalized) for t in leads if t.screen == 'inspect'}),
                  scripts={p.name: checksum(p) for p in (Path(__file__), HERE / 'task_history.py',
                            HERE / 'task_evidence.py', HERE / 'session_tasks.json', HERE / 'session_bench.py')})
    (output / 'manifest.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')
    verify(output, private)
    return report


def verify(output, private=None):
    """Check the public accounting and seals without displaying any private locator."""
    report = json.loads((output / 'manifest.json').read_text())
    ledger = output / 'ledger.csv'
    if checksum(ledger) != report['ledger_sha256']:
        raise ValueError('ledger hash mismatch')
    with ledger.open(newline='') as f:
        rows = list(csv.DictReader(f))
    expected = sum(c.get('user_records', 0) - c.get('no_repair_cue', 0)
                   for repo in report['coverage'].values() for c in repo['sources'].values())
    if expected != len(rows) or len({r['id'] for r in rows}) != len(rows):
        raise ValueError('missing or duplicate leads')
    if (Counter(r['screen'] for r in rows) != report['screen'] or
            Counter(r['evidence'] for r in rows if r['screen'] == 'inspect') != report['evidence']):
        raise ValueError('inconsistent qualification counts')
    assignment = {}
    selected = set()
    for row in rows:
        family, split = row['family'], row['reserve']
        if split not in report['splits'] or assignment.setdefault(family, split) != split:
            raise ValueError('unassigned or overlapping family')
        if row['selected'] == '1':
            if (split == 'excluded' or row['screen'] != 'inspect' or
                    row['evidence'] != 'audit_candidate' or family in selected):
                raise ValueError('ineligible or repeated representative')
            selected.add(family)
    for split in ('excluded', 'calibration', 'sealed'):
        data = report['splits'][split]
        group = [r for r in rows if r['reserve'] == split]
        if (len(group) != data['rows'] or len({r['family'] for r in group}) != data['families']
                or [r['id'] for r in group if r['selected'] == '1'] != data['selected']):
            raise ValueError('split manifest mismatch')
        if private is not None and checksum(private / (split + '.jsonl')) != data['private_sha256']:
            raise ValueError('private partition hash mismatch')


async def run(archive, output, repos=HERE.parents[1], cutoff=CUTOFF, key=None):
    """Fresh public snapshot and a separate, owner-only locator directory."""
    until = timestamp(cutoff)
    coverage, leads = {}, []
    excluded = {task['revision'] for task in TASKS.values()}
    for name in REPOS:
        repo = Path(repos) / name
        history = History(repo, until)
        counts = defaultdict(Counter)
        coverage[name] = dict(sources=counts, shallow=history.shallow)
        async for turns in requests(archive, repo, until, counts):
            stats = counts[turns[0].source]
            stats['streams'] += 1
            stats['user_records'] += len(turns)
            batch = screen(turns)
            stats['no_repair_cue'] += len(turns) - len(batch)
            inspect = [t for t in batch if t.screen == 'inspect']
            if inspect:
                await receipts(archive, [t.prompt for t in inspect], until)
                for t in inspect:
                    t.evidence = history.qualify(t.prompt, t.issue, excluded, t.facts)
            leads.extend(batch)
    folder = Path(tempfile.mkdtemp(prefix='jackal-phase1-', dir='/var/tmp'))
    private = folder / 'locators'
    report = publish(leads, coverage, Path(output), private, key or secrets.token_bytes(32), until)
    return private, report
