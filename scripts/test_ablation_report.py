"""Synthetic edge cases for ablation_report.py: python3 -m unittest scripts/test_ablation_report.py"""
import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ablation_report as report  # noqa: E402

T, U = report.TASKS[:2]
LINE_A = 'def resolve_cli_version(dev_source=None):'
LINE_B = 'raise ValueError("effect update limit")'
SHARED = 'from pathlib import Path, PurePosixPath'
REMOVED = dict(full=None, highest='o1', lowest='o2', random='o3', oldest='o1')


def call(cid, name, args, content=''):
    return dict(id=cid, name=name, args=args, content=content)


def result(task, checkpoint, repetition, arm, status='finished', claim=None, after=(), ranks=(1, 3, 2),
           removed=None):
    observations = [dict(id=f'o{i + 1}', tokens=[100, 90, 10][i], rank=r) for i, r in enumerate(ranks)]
    removed = removed or REMOVED[arm]
    return dict(
        task=task, checkpoint=checkpoint, repetition=repetition, arm=arm, removed=removed,
        removed_tokens=next((o['tokens'] for o in observations if o['id'] == removed), 0),
        seconds=10, fresh=100, cached=50, output=20, model='m', usd=0.5, status=status, claim=claim,
        observations=observations, after=list(after),
        before=[call('o1', 'read_file', dict(path='a.py', hashline=True), f'1:ab|{SHARED}\n2:cd|{LINE_A}'),
                call('o2', 'read_file', dict(path='b.py'), f'{SHARED}\n    {LINE_B}'),
                call('o3', 'list_dir', dict(path='.'), 'a.py\nb.py')])


class Report(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.count = 0

    def put(self, verdict, *args, **kw):
        self.count += 1
        path = self.root / 'runs' / f'r{self.count:03d}'
        path.mkdir(parents=True)
        (path / 'result.json').write_text(json.dumps(result(*args, **kw)))
        if verdict:
            (path / 'grade.json').write_text(json.dumps(dict(verdict=verdict, detail='raw log')))

    def analyze(self):
        return report.analyze(report.load_root(self.root))

    def test_missing_pairs_duplicates_and_bounds(self):
        self.put('fail', T, 'early', 0, 'highest')
        self.put('pass', T, 'early', 0, 'lowest')
        self.put('pass', T, 'early', 1, 'highest')
        self.put('pass', T, 'early', 1, 'lowest')
        self.put('fail', U, 'early', 0, 'highest')
        self.put(None, U, 'early', 0, 'lowest', status='infra')
        self.put('pass', U, 'early', 1, 'highest')
        self.put('pass', U, 'early', 1, 'lowest')
        self.put('fail', U, 'early', 1, 'lowest')  # two scorable attempts: neither may be chosen
        self.put('pass', U, 'early', 2, 'highest')
        self.put('pass', U, 'early', 2, 'lowest')
        self.put('infra', U, 'early', 2, 'lowest')  # an infra retry leaves the scorable one in place
        self.put('pass', U, 'late', 0, 'lowest')  # unpaired
        out = self.analyze()
        primary = out['primary']
        success = primary['metrics']['success']
        self.assertEqual((primary['a'], primary['b'], primary['pairs']), ('highest', 'lowest', 3))
        self.assertEqual(primary['unpaired_groups'], 7 * 2 * 3 - 3)
        self.assertEqual(success['estimate'], 0.25)  # tasks weigh equally: T 0.5, U 0
        self.assertAlmostEqual(success['pooled'], 1 / 3, 6)
        self.assertEqual(success['by_task'], {T: dict(mean=0.5, n=2), U: dict(mean=0, n=1)})
        self.assertEqual(success['discordance'], dict(both=2, a_only=0, b_only=1, neither=0))
        lower, upper = success['bounds']
        self.assertAlmostEqual(lower, (-0.5 - 0.5 - 5) / 7, 6)
        self.assertAlmostEqual(upper, (5 / 6 + 4 / 6 + 5) / 7, 6)
        self.assertEqual(out['fates'], dict(duplicate=2, infra=2, scored=9))
        self.assertEqual([d['kept'] is None for d in out['coverage']['duplicates']], [True, False])
        self.assertEqual(out['coverage']['scored_cells'], 9)
        self.assertTrue(any(w.startswith('partial: ') for w in out['warnings']))

    def test_assignment_and_inconsistent_prefix(self):
        self.put('pass', T, 'early', 0, 'highest', ranks=(3, 1, 2))  # evicted o1 but o2 ranks first
        self.put('pass', T, 'early', 0, 'lowest', ranks=(3, 1, 2), removed='o1')
        self.put('fail', T, 'late', 0, 'highest')
        self.put('pass', T, 'late', 0, 'lowest', ranks=(1, 2, 3), removed='o3')  # group prefix disagrees
        self.put('fail', T, 'early', 1, 'highest', ranks=(1,))
        self.put('pass', T, 'early', 1, 'lowest', ranks=(1,), removed='o1')  # identical treatments
        out = self.analyze()
        fates = {(a['checkpoint'], a['repetition'], a['arm']): a['fate'] for a in out['attempts']}
        self.assertEqual(fates[('early', 0, 'highest')], 'misassigned')
        self.assertEqual(fates[('early', 0, 'lowest')], 'scored')
        self.assertEqual((fates[('late', 0, 'highest')], fates[('late', 0, 'lowest')]),
                         ('inconsistent', 'inconsistent'))
        self.assertEqual(out['coverage']['inconsistent_groups'], [[T, 'late', 0]])
        self.assertEqual((out['primary']['pairs'], out['primary']['same_removal']), (0, 1))
        self.assertTrue(any('evicted the same observation' in w for w in out['warnings']))

    def test_equal_ids_with_different_contents_are_not_paired(self):
        self.put('fail', T, 'early', 0, 'highest')
        self.put('pass', T, 'early', 0, 'lowest')
        runs = report.load_root(self.root)
        runs[0]['result']['before'][0]['content'] = 'different revision'
        out = report.analyze(runs)
        self.assertEqual(out['primary']['pairs'], 0)
        self.assertEqual(out['coverage']['inconsistent_groups'], [[T, 'early', 0]])

    def test_reexposure_already_seen_without_eviction(self):
        again = [call('c1', 'run_command', dict(cmd='cat a.py'), LINE_A)]
        self.put('pass', T, 'early', 0, 'full', after=again)
        self.put('fail', T, 'early', 0, 'highest', after=again)
        self.put('pass', T, 'early', 0, 'lowest')
        self.put('pass', T, 'late', 0, 'full')
        self.put('pass', T, 'late', 0, 'highest', after=again)  # no matching lowest
        reuse = self.analyze()['full_context_reuse']
        self.assertEqual(reuse['delta_reexposed']['estimate'], 0.5)
        self.assertEqual(reuse['extra_reexposure']['pairs'], 1)
        self.assertEqual(reuse['extra_reexposure']['estimate'], 0)

    def test_reuse_recovery_claims_and_public_outputs(self):
        full_after = [
            call('c1', 'edit_file', dict(path='c.py', old_text=f'x\n{SHARED}\n', new_text='y')),
            call('c2', 'run_command', dict(cmd='cat b.py'), f'{LINE_B}\n'),
            call('c3', 'edit_file', dict(path='b.py', old_text=f'    {LINE_B}', new_text='pass')),
            call('c4', 'edit_file', dict(path='a.py', old_text=LINE_A, new_text='pass')),
            call('c5', 'read_file', dict(path='a.py', hashline=True), ''),
        ]
        self.put('pass', T, 'early', 0, 'full', status='limit', claim=True, after=full_after)
        self.put('pass', T, 'early', 0, 'highest', claim=True,
                 after=[call('c1', 'read_file', dict(path='a.py', offset=2), LINE_A)])
        out = self.analyze()
        reuse = out['full_context_reuse']
        self.assertEqual(reuse['runs'], 1)
        self.assertEqual({k: reuse['highest'][k] for k in ('reused', 'reread_exact', 'referenced')},
                         dict(reused=1, reread_exact=1, referenced=1))
        self.assertEqual({k: reuse['lowest'][k] for k in ('reused', 'reexposed', 'referenced')},
                         dict(reused=0, reexposed=1, referenced=0))
        self.assertEqual(reuse['delta_referenced']['estimate'], 1)
        full, highest = out['arms']['full'], out['arms']['highest']
        self.assertEqual((full['passes'], full['false_claims'], full['pass_not_finished']), (0, 1, 1))
        self.assertEqual(full['repeated_calls_mean'], 1)
        self.assertEqual((highest['passes'], highest['false_claims']), (1, 0))
        self.assertEqual({k: highest['recovery'][k] for k in ('reread_exact', 'reread_target', 'reexposed')},
                         dict(reread_exact=0, reread_target=1, reexposed=1))
        self.assertEqual(highest['recovery']['calls_to_recover_median'], 0)
        comparison = next(c for c in out['comparisons'] if (c['a'], c['b']) == ('highest', 'full'))
        self.assertEqual(comparison['metrics']['success']['estimate'], -1)

        csv_path = self.root / 'public.csv'
        stdout = io.StringIO()
        argv = sys.argv
        try:
            sys.argv = ['ablation_report.py', str(self.root), '--csv', str(csv_path)]
            with contextlib.redirect_stdout(stdout):
                report.main()
        finally:
            sys.argv = argv
        public = csv_path.read_text()
        self.assertEqual(len(public.splitlines()), 3)
        for raw in (LINE_A, LINE_B, 'raw log', 'cat b.py'):
            self.assertNotIn(raw, public)
            self.assertNotIn(raw, stdout.getvalue())


if __name__ == '__main__':
    unittest.main()
