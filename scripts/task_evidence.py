"""Read local Git objects, never check out or execute historical code."""
import os
import re
import subprocess
from collections import defaultdict
from functools import cache
from pathlib import PurePosixPath

from session_bench import git


SHA = re.compile(r'[a-f0-9]{7,40}')
CLOSES = re.compile(r'\b(?:close[sd]?|fix(?:es|ed)?|resolve[sd]?)\s+(?:issue\s+)?#(\d+)\b', re.I)
CODE = {'.py', '.jac', '.js', '.mjs', '.ts', '.tsx'}
TEST = re.compile(r'(^test_|[._]test\.|\.spec\.)')
ASSERTION = re.compile(rb'\b(?:assert\b|assert[A-Z]\w*\(|expect\(|pytest\.raises\()')
CASE = re.compile(rb'(?m)^\s*(?:def test_\w+|test\s+["\']|(?:it|test)\()')


def source_kind(path):
    if path.suffix not in CODE or any(s in path.parts for s in ('fixtures', 'vendor', 'node_modules', 'examples')):
        return None
    if TEST.search(path.name):
        return 'test'
    if not {'test', 'tests', '__tests__', 'e2e'} & set(path.parts):
        return 'production'
    return None


class History:
    def __init__(self, repo, until):
        self.repo = repo
        self.until = int(until.timestamp())
        self.env = dict(os.environ, GIT_NO_LAZY_FETCH='1', GIT_NO_REPLACE_OBJECTS='1',
                        GIT_LITERAL_PATHSPECS='1', GIT_OPTIONAL_LOCKS='0')
        self.shallow = self.read('rev-parse', '--is-shallow-repository').strip() == b'true'

    def read(self, *args):
        return git(self.repo, *args, env=self.env, stderr=subprocess.PIPE)

    @cache
    def revision(self, token):
        if not SHA.fullmatch(token):
            return None
        try:
            sha = self.read('rev-parse', '--verify', '--quiet', token + '^{commit}').strip().decode()
        except subprocess.CalledProcessError as e:
            if e.returncode == 1:
                return None
            raise
        parts = self.read('show', '-s', '--format=%ct %P', sha).decode().split()
        return sha, int(parts[0]), parts[1:]

    @cache
    def resolutions(self):
        # A later issue closure can supply a reference even if the original attempt failed.
        index = defaultdict(set)
        entries = self.read('log', '--all', '--no-merges', '-z', '--format=%H %ct %B',
                            '--extended-regexp', '--regexp-ignore-case',
                            '--grep=(fix(es|ed)?|close[sd]?|resolve[sd]?) +(issue +)?#[0-9]+')
        for row in entries.decode(errors='replace').split('\0'):
            if row:
                sha, stamp, body = row.split(' ', 2)
                if int(stamp) < self.until:
                    for issue in CLOSES.findall(body):
                        index[issue].add((sha, int(stamp)))
        return index

    def regression(self, base, targets, changed):
        # Require a distinct, unchanged sibling suite in the same language.
        for folder, suffix in sorted({(p.parent, p.suffix) for p in map(PurePosixPath, targets)}):
            args = ('--', f'{folder}/') if folder.parts else ()
            entries = self.read('ls-tree', '-z', base, *args)
            for record in entries.split(b'\0'):
                if not record.startswith(b'100'):
                    continue
                meta, name = record.split(b'\t', 1)
                path = PurePosixPath(name.decode())
                if path not in changed and path.suffix == suffix and source_kind(path) == 'test':
                    data = self.read('cat-file', 'blob', meta.split()[2].decode())
                    if CASE.search(data) and ASSERTION.search(data):
                        return str(path)
        return ''

    @cache
    def evidence(self, base, ref):
        options = ('diff', '--no-ext-diff', '--no-textconv', '--no-renames')
        raw = self.read(*options, '--raw', '-z', base, ref).split(b'\0')
        prod, tests, targets = [], set(), []
        for meta, name in zip(raw[::2], raw[1::2]):
            path = PurePosixPath(name.decode())
            mode = meta.split()[1]
            kind = source_kind(path)
            if kind == 'test':
                tests.add(path)
            if not mode.startswith(b'100'):
                continue
            if kind == 'production':
                prod.append(str(path))
            elif kind == 'test':
                patch = self.read(*options, '-U0', base, ref, '--', str(path))
                if any(line.startswith(b'+') and ASSERTION.search(line) for line in patch.splitlines()):
                    data = self.read('cat-file', 'blob', f'{ref}:{path}')
                    if CASE.search(data):
                        targets.append(str(path))
        return dict(production=prod, targets=targets,
                    regression=self.regression(base, targets, tests))

    def qualify(self, prompt, issue, excluded, facts):
        start = int(prompt.at.timestamp())
        if prompt.head:
            known = self.revision(prompt.head)
            if not known:
                return 'missing_head_object'
            if known[1] > start:
                return 'head_after_request'
            facts.update(base=known[0], base_source='recorded_head')
        if len(prompt.commits) > 1:
            return 'multiple_commits'
        if prompt.commits:
            token, end = next(iter(prompt.commits.items()))
            method = 'turn_receipt'
        elif issue:
            refs = [sha for sha, stamp in self.resolutions().get(issue, ()) if stamp >= start]
            if len(refs) > 1:
                return 'multiple_closures'
            if not refs:
                return 'no_reference'
            token, end = refs[0], self.until - 1
            method = 'issue_closure'
        else:
            return 'no_reference'
        revision = self.revision(token)
        if not revision:
            return 'missing_reference_object'
        ref, stamp, parents = revision
        facts.update(reference=ref, reference_source=method)
        if ref in excluded:
            return 'development'
        if not start <= stamp <= end or stamp >= self.until:
            return 'reference_out_of_time'
        if len(parents) != 1:
            return 'no_unique_parent'
        parent = self.revision(parents[0])
        if not parent:
            return 'missing_parent_object'
        if parent[1] > start:
            return 'parent_after_request'
        if prompt.head and facts['base'] != parent[0]:
            return 'parent_mismatch'
        if not prompt.head:
            facts.update(base=parent[0], base_source='reference_parent')
        if ref[:7] in prompt.text.lower() or re.search(r'(?m)^diff --git |^@@ -\d+', prompt.text):
            return 'possible_solution_in_prompt'
        evidence = self.evidence(parent[0], ref)
        facts.update(evidence)
        if not evidence['production']:
            return 'no_production_change'
        if not evidence['targets']:
            return 'no_new_test_assertion'
        if not evidence['regression']:
            return 'no_regression_suite'
        return 'audit_candidate'
