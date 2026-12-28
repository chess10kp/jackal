"""Run from checkout root in OMP Python eval, Python 3.14+:
import sys; sys.path.insert(0, 'scripts')
import execution_experiments as experiments
print(await experiments.run(archive))
"""
import csv
import json
import re
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

from execution_corpus import Corpus, digest, streams


def template(command):
    # Preserve switches, pipeline structure and subcommands. Not a shell parser.
    command = re.sub(r'(?<!\S)(?:[^\s;|&<>]*/[^\s;|&<>]*|[\w.-]+\.(?:jac|py|ts|js|json|md|log))(?=$|[\s;|&<>])', '<path>', command)
    return re.sub(r'\b(?:[a-f0-9]{8,}|\d+)\b', '<n>', command)


DIAGNOSTICS = {
    'missing_command': r'command not found|: not found\b',
    'missing_file': r'no such file or directory|file not found',
    'permission': r'permission denied|operation not permitted',
    'missing_module': r'ModuleNotFoundError|cannot find module',
    'timeout': r'timed out|timeout exceeded',
    'syntax': r'SyntaxError|syntax error',
    'assertion': r'AssertionError|assertion failed',
    'memory': r'out of memory|cannot allocate memory',
    'git': r'^fatal:',
}


def diagnostic(text):
    if not text:
        return None
    code = re.search(r'\bE\d{4}\b', text)
    if code:
        return code.group()
    for label, pattern in DIAGNOSTICS.items():
        if re.search(pattern, text, re.I | re.M):
            return label
    return None


def root_session(event):
    if event.source == 'codex':
        return event.stream
    # Child streams live under a directory named after their parent transcript.
    parts = Path(event.stream).parts
    pos = len(parts) - 1 - parts[::-1].index('sessions')
    return event.source, parts[pos + (1 if event.source == 'jackal' else 2)].removesuffix('.jsonl')


def read_key(path):
    if not path or '://' in path:
        return None
    file = Path(path.split(':', 1)[0])
    if file.is_absolute():
        if not file.is_relative_to(Path.cwd()):
            return None
        file = file.relative_to(Path.cwd())
    if '..' in file.parts or not file.suffix:
        return None
    return digest(str(file))


def recurrence(groups):
    repeated = [counts for counts in groups.values() if len(counts) > 1]
    return dict(groups=len(groups), across_sessions=len(repeated),
                failures_in_repeated_groups=sum(c.total() for c in repeated))


class Experiments:
    def __init__(self):
        self.groups = {k: defaultdict(Counter) for k in ('exact', 'template', 'output', 'diagnostic')}
        self.labels = Counter()
        self.retries = Counter()
        self.history = defaultdict(list)
        self.previous = {}
        self.edits = Counter()
        self.failures = {}

    def pair(self, call, result):
        session = root_session(call)
        turn = call.stream, call.turn
        args = call.payload if isinstance(call.payload, dict) else {}
        if result.error is None or call.turn != result.turn:
            return
        if call.tool in ('edit', 'write') and not result.error:
            self.edits[turn] += 1
        if call.tool == 'read' and not result.error and call.at and result.at:
            file = read_key(args.get('path'))
            if not file:
                return
            old = self.previous.get(turn)
            if old and old[0] != file and old[1] < call.sequence:
                self.history[session].append((datetime.fromisoformat(call.at),
                    datetime.fromisoformat(result.at), 'read', old[0], file))
            self.previous[turn] = file, result.sequence
        if call.tool != 'bash' or not args.get('command'):
            return
        command = args['command']
        exact = digest((call.source, args.get('cwd'), command))
        shape = digest((call.source, args.get('cwd'), template(command)))
        if result.error:
            self.groups['exact'][exact][session] += 1
            self.groups['template'][shape][session] += 1
            if result.payload:
                self.groups['output'][digest(result.payload)][session] += 1
            label = diagnostic(result.payload)
            if label:
                self.groups['diagnostic'][label][session] += 1
            self.labels['numbered' if label and label.startswith('E') else label or 'unclassified'] += 1
        # Grouped Codex items lack reliable start/end times for causal replay.
        if call.source == 'codex' or not call.at or not result.at:
            return
        key = turn, shape
        old = self.failures.pop(key, None)
        if old and old[0] < call.sequence:
            _, before, edits, signature = old
            change = ('same' if before == exact else 'changed',
                      'edit' if self.edits[turn] > edits else 'no_edit',
                      'error' if result.error else 'ok')
            self.retries[change] += 1
            if not result.error and signature:
                self.history[session].append((datetime.fromisoformat(call.at),
                    datetime.fromisoformat(result.at), 'recovery', signature, exact))
        if result.error:
            signature = (shape, label) if label else None
            self.failures[key] = result.sequence, exact, self.edits[turn], signature
            self.history[session].append((datetime.fromisoformat(call.at),
                datetime.fromisoformat(result.at), 'failure', signature, None))

    def replay(self):
        # Freeze training for each held-out session before its first scored event.
        reads = defaultdict(Counter)
        popular = Counter()
        recoveries = defaultdict(Counter)
        scores = Counter()
        train = sorted(self.history.values(), key=lambda rows: max(r[1] for r in rows))
        i = 0
        for rows in sorted(self.history.values(), key=lambda rows: min(r[0] for r in rows)):
            start = min(r[0] for r in rows)
            while i < len(train) and max(r[1] for r in train[i]) < start:
                for _, _, kind, key, target in train[i]:
                    if kind == 'read':
                        reads[key][target] += 1
                        popular[target] += 1
                    elif kind == 'recovery':
                        recoveries[key][target] += 1
                i += 1
            common = [file for file, _ in popular.most_common(6)]
            for _, _, kind, key, target in rows:
                if kind == 'read':
                    scores['transitions'] += 1
                    predictions = [file for file, _ in reads[key].most_common(5)]
                    scores['known_source'] += bool(predictions)
                    scores['edge_top5'] += target in predictions
                    scores['popular_top5'] += target in [f for f in common if f != key][:5]
                elif kind == 'failure':
                    scores['failures'] += 1
                    scores['prior_recovery'] += bool(recoveries.get(key))
                else:
                    scores['classified_recoveries'] += 1
                    scores['same_successful_command'] += target in recoveries[key]
        return dict(scores)


async def run(archive, output=Path('scripts')):
    corpus, experiments = Corpus(), Experiments()
    async for source, events in streams(archive, Path.cwd()):
        corpus.ingest(source, events, on_pair=experiments.pair)
    report = corpus.report()
    # Tool names can come from private extensions. Only publish known built-ins.
    report['tool_bytes'] = [(k, n) for k, n in report['tool_bytes']
                            if k in ('bash', 'read', 'hub', 'edit', 'grep', 'eval', 'write')]
    snapshot = dict(version=1, captured=datetime.now(timezone.utc).isoformat(), corpus=report,
                    recurrence={name: recurrence(groups) for name, groups in experiments.groups.items()},
                    diagnostics=dict(experiments.labels), replay=experiments.replay())
    folder = output / ('execution_corpus_v1_' + snapshot['captured'].replace(':', '-'))
    folder.mkdir(parents=True)
    (folder / 'execution_corpus_results.json').write_text(json.dumps(snapshot, indent=2, sort_keys=True) + '\n')
    with (folder / 'execution_corpus_distribution.csv').open('w', newline='') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow(['percentile', 'bytes'])
        writer.writerows(report['percentiles'].items())
    with (folder / 'execution_corpus_recoveries.csv').open('w', newline='') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow(['command', 'intervening_edit', 'outcome', 'count'])
        for key, count in sorted(experiments.retries.items()):
            writer.writerow([*key, count])
    return folder
