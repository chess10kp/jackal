"""Adversarial boundaries of Phase 1; uses temporary local Git object stores."""
import csv
import json
import tempfile
import unittest
from pathlib import Path

from session_bench import git
from task_evidence import History
from task_history import Request, attach_receipts, timestamp
from task_mining import Lead, partition, publish, screen, verify


AT = timestamp('2026-06-14T12:00:00Z')
UNTIL = timestamp('2026-06-15T00:00:00Z')


def prompt(stream, text='Fix the wrong return value in widget.py', turn=1):
    return Request('jackal', 'pi', stream, turn, AT, text)


class BoundaryTest(unittest.TestCase):
    def test_receipts_cannot_cross_turns_or_come_from_arbitrary_output(self):
        a, b = prompt('private'), prompt('private', turn=2)
        def event(kind, text, ident='a', at=AT):
            return dict(kind=kind, text=text, at=at.isoformat(), tool='bash', callId=ident,
                        args={'command': text}, isError=False)
        receipt = '[main abcd123] fix widget'
        attach_receipts([a, b], [event('user', a.text), event('call', 'git commit'),
            event('user', b.text), event('result', receipt), event('call', 'git log'),
            event('result', receipt), event('call', 'git commit'), event('result', '[main badf00d] late', at=UNTIL),
            event('call', 'git commit', 'b'), event('result', receipt, 'b')], UNTIL)
        self.assertEqual(a.commits, {})
        self.assertEqual(b.commits, {'abcd123': int(AT.timestamp())})

    def test_quarantine_propagates_across_copies_and_tickets(self):
        a = prompt('old', 'Fix error in private.py for issue #2211')
        a.source, a.at = 'omp', timestamp('2026-12-27T10:00:00Z')
        b = prompt('copy', a.text)
        c = prompt('other', 'A test fails in issue #2211')
        d = prompt('other', 'Repair test falling over in other.py', 2)
        leads = screen([a]) + screen([b]) + screen([c, d])
        partition(leads, b'example')
        self.assertEqual(len({t.family for t in leads}), 1)
        self.assertEqual({t.split for t in leads}, {'excluded'})
        self.assertEqual({t.screen for t in leads}, {'development'})

    def test_screen_distinguishes_review_and_multi_issue_from_a_report(self):
        prompts = ['Review PR #1234: fix wrong widget.py', 'Fix errors #1234 and #5678 in tests',
                   'You are fixing the bug in widget.py', 'It crashed', 'The test in widget.py failed']
        self.assertEqual([screen([prompt('private', x)])[0].screen for x in prompts],
                         ['review_or_maintenance', 'multiple_tickets', 'automation',
                          'no_technical_anchor', 'inspect'])

    def test_one_choice_per_family_no_private_material_and_no_silent_tampering(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            def dataset():
                return [Lead(prompt(f'/private/session-{i}', f'Fix bug in secret_{i}.py'),
                             'inspect', facts={'reference': f'private-revision-{i//2}'},
                             evidence='audit_candidate') for i in range(10)]
            counts = {'jackal': {'sources': {'pi': {'user_records': 10}}}}
            loc = root / 'private'
            out = root / 'public'
            report = publish(dataset(), counts, out, loc, b'key', UNTIL)
            repeat = publish(list(reversed(dataset())), counts, root / 'other', root / 'map2', b'key', UNTIL)
            self.assertEqual(report, repeat)
            self.assertEqual(len(report['splits']['sealed']['selected']), 4)
            self.assertEqual(len(report['splits']['calibration']['selected']), 1)
            with (out / 'ledger.csv').open() as f:
                rows = list(csv.DictReader(f))
            self.assertEqual(len({r['family'] for r in rows if r['selected'] == '1'}), 5)
            for path in out.iterdir():
                self.assertNotRegex(path.read_text(), r'secret_|private-revision|session-|/private/')
            self.assertEqual(loc.stat().st_mode & 0o077, 0)
            self.assertNotIn('secret_', (loc / 'sealed.jsonl').read_text())
            (loc / 'sealed.jsonl').write_text('')
            with self.assertRaisesRegex(ValueError, 'partition hash'):
                verify(out, loc)
            manifest = out / 'manifest.json'
            report['splits']['calibration']['selected'] = []
            manifest.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'split manifest'):
                verify(out)


class ObjectTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        git(self.repo, 'init', '-q', '--object-format=sha1')
        self.files = {'widget.py': 'value = 0', 'test_other.py': 'def test_other():\n    assert flag'}
        self.base = self.snapshot(self.files, -120)
        self.changes = dict(self.files, **{'widget.py': 'value = 1',
            'test_widget.py': 'def test_value():\n    assert value == 1'})
        self.fixed = self.snapshot(self.changes, 10, self.base)
        git(self.repo, 'update-ref', 'refs/heads/fixture', self.fixed)
        self.history = History(self.repo, UNTIL)

    def snapshot(self, files, offset, parent=None):
        def obj(*args, data):
            return git(self.repo, *args, input=data.encode()).decode().strip()
        blobs = {name: obj('hash-object', '-w', '--stdin', data=data) for name, data in files.items()}
        tree = obj('mktree', data=''.join(f'100644 blob {sha}\t{name}\n' for name, sha in sorted(blobs.items())))
        root = obj('mktree', data=f'040000 tree {tree}\tmodule\n')
        who = f'Fixture <fixture@example.invalid> {int(AT.timestamp()) + offset} +0000'
        header = f'tree {root}\n' + (f'parent {parent}\n' if parent else '')
        return obj('hash-object', '-w', '-t', 'commit', '--stdin',
                   data=header + f'author {who}\ncommitter {who}\n\nFixes #2468\n')

    def assess(self, ref, text='Fix failure in widget.py', head=''):
        p = prompt('s', text)
        p.commits[ref[:10]] = int(AT.timestamp()) + 60
        p.head = head
        return self.history.qualify(p, '', set(), {})

    def test_later_closure_can_supply_a_reference_for_an_unsolved_turn(self):
        p = prompt('s', 'Fix failure for issue #2468 in widget.py')
        facts = {}
        result = self.history.qualify(p, '2468', set(), facts)
        self.assertEqual(result, 'audit_candidate')
        self.assertEqual(facts['base'], self.base)
        self.assertEqual(facts['targets'], ['module/test_widget.py'])
        self.assertEqual(facts['regression'], 'module/test_other.py')
        self.assertEqual(self.history.qualify(p, '2468', {self.fixed}, {}), 'development')

    def test_unavailable_future_and_leaked_solutions_are_not_admitted(self):
        self.assertEqual(self.assess('abcdef0123'), 'missing_reference_object')
        self.assertEqual(self.assess(self.fixed, head=self.fixed), 'head_after_request')
        self.assertEqual(self.assess(self.fixed, head=self.snapshot(self.files, -5)), 'parent_mismatch')
        self.assertEqual(self.assess(self.fixed, text='Fix using ' + self.fixed[:8]), 'possible_solution_in_prompt')
        self.assertEqual(self.assess(self.snapshot(self.changes, 400, self.base)), 'reference_out_of_time')

    def test_changed_tests_cannot_double_as_the_untouched_regression_suite(self):
        changes = dict(self.changes, **{'test_other.py': 'def test_other():\n    assert new_flag'})
        self.assertEqual(self.assess(self.snapshot(changes, 10, self.base)), 'no_regression_suite')
        changes = dict(self.changes, **{'test_widget.py': 'def test_value():\n    pass'})
        self.assertEqual(self.assess(self.snapshot(changes, 10, self.base)), 'no_new_test_assertion')
        changes = dict(self.changes, **{'widget.py': self.files['widget.py']})
        self.assertEqual(self.assess(self.snapshot(changes, 10, self.base)), 'no_production_change')
