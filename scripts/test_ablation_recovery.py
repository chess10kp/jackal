"""Recovery intervention edge cases using real offline Jackal and disposable workspaces."""
import shutil
import tempfile
import time
import unittest
from argparse import Namespace
from pathlib import Path

import ablation as ab
import ablation_report as report
import recovery as trial
import recovery_order
import recovery_report as score
from session_bench import apply_candidate


FIRST = 'def important_source_value() -> int:'
SECOND = 'def another_source_value() -> str:'
COMMON = 'import shared_runtime_configuration'


class ReadTwice:
    """Choose the patch from the two visible reads, not the condition label."""
    def ask(self, label, request, instruction, shape, timeout):
        calls = ab.observations(request['messages'])[3:]
        if not calls:
            commands = ['echo shared > progress.py; cat first.py']
        elif len(calls) == 1:
            commands = ['cat progress.py; nl -ba first.py']
        elif len(calls) == 2:
            visible = sum(FIRST in c['content'] for c in calls)
            commands = [f'echo {visible} >> progress.py']
        else:
            commands = []
        return dict(commands=commands, answer='done', solved=True), dict(fresh=1, cached=0, output=1)


class Recovery(unittest.TestCase):
    def test_resuming_an_already_windowed_read_preserves_its_boundary(self):
        tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        binary = ab.HERE.parent / 'app/.jac/bin/ablation'
        (tmp / 'first.py').write_text(FIRST)
        with ab.Jackal(binary, tmp, True) as loop:
            request = loop.exchange(dict(task='recover', iterations=3))
        prefix = 'exit=0\n'
        text = prefix + ' word' * (2047 - len(ab.TOKENIZER.encode_ordinary(prefix))) + '\nmore than fits'
        prior = dict(id='o1', args=dict(cmd='cat source'), content=text)
        request['messages'].extend(recovery_order.batch([prior], 0))
        ab.project(request, 0, 2048)
        window = request['messages'][-1]['content']
        self.assertTrue(window.endswith('word\n\n[truncated]'))
        result = dict(before=[], after=[])
        ab.drive(binary, tmp, ReadTwice(), 'fork', request, 2, result, [], time.monotonic(),
                 lambda view: len(ab.observations(view['messages'])) > 1)
        self.assertEqual(result['after'][0]['content'], window)
        self.assertIn(FIRST, result['after'][1]['content'])

    def test_search_locations_and_overlaps(self):
        before = [dict(id='a', content=f'file.py:12:  {FIRST}\n{COMMON}\n{SECOND}',
                       args=dict(cmd='cat file.py')),
                  dict(id='b', content=f'  9\t{COMMON}', args=dict(cmd=SECOND))]
        evidence = trial.targets(before, 'a')
        self.assertEqual(evidence, {FIRST})
        raw = f'exit=0\n9:{FIRST}\n{COMMON}\n{SECOND}\n    {FIRST}'
        self.assertEqual(trial.filter_output(raw, evidence, False), (raw, 2))
        self.assertEqual(trial.filter_output(raw, evidence, True),
                         (f'exit=0\n{trial.WITHHELD}\n{COMMON}\n{SECOND}\n{trial.WITHHELD}', 2))

    def test_mid_edit_split_repeated_reads_and_shared_no_hit(self):
        tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        args = Namespace(source=tmp / 'source', root=tmp / 'root', binary=ab.HERE.parent / 'app/.jac/bin/ablation')
        task = report.TASKS[0]
        base = args.source / 'base' / task
        base.mkdir(parents=True)
        (base / 'first.py').write_text(f'{FIRST}\n{COMMON}\n')
        (base / 'second.py').write_text(f'{SECOND}\n{COMMON}\n')
        with ab.Jackal(args.binary, base, True) as loop:
            loop.exchange(dict(task='recover', iterations=4))
            loop.exchange(ab.tool_packet(['cat first.py', 'cat second.py'], 0))
            request = loop.exchange(ab.tool_packet(['echo unrelated'], 2))
        obs = [dict(id='o1', rank=1, tokens=30), dict(id='o2', rank=2, tokens=30)]
        state = dict(request=request, observations=obs, iterations=4)
        folder = args.source / 'states' / task
        folder.mkdir(parents=True)
        ab.save(folder / 'early.json', state)
        for name in ('ready', 'runs'):
            (args.root / name).mkdir(parents=True)
        group = {}
        for rank in trial.RANKS:
            job = (task, 'early', 0, rank)
            trial.pair(args, ReadTwice(), job)
            for access in trial.ACCESS:
                path = args.root / 'runs' / f'{task}-early-0-{rank}-{access}'
                tree = tmp / f'{rank}-{access}'
                shutil.copytree(base, tree)
                patch = path / 'patch.diff'
                apply_candidate(tree, '.', patch.read_bytes())
                content = (tree / 'progress.py').read_text()
                masked = rank == 'highest' and access == 'restricted'
                self.assertEqual(content, 'shared\n0\n' if masked else 'shared\n2\n')
                ab.save(path / 'grade.json', dict(verdict='pass' if content.endswith('2\n') else 'fail'))
                run = report.load(path)
                run['patch'] = ab.digest(patch)
                group[rank, access] = run
                self.assertEqual(run['result']['shared_decisions'], 1 if rank == 'highest' else 4)
                self.assertEqual(run['result']['matches'], [[1, 1], [2, 1]] if rank == 'highest' else [])
            score.check_pair(group[rank, 'cheap'], group[rank, 'restricted'])
        stats = score.analyze({(task, 'early', 0): group})
        self.assertEqual(stats['interaction_high_minus_low']['estimate'], 1)
        self.assertEqual(stats['unique_decisions'], 11)
        self.assertEqual(stats['cells']['highest_restricted']['later_matching_calls'], 1)
        self.assertEqual(stats['cells']['lowest_restricted']['later_matching_calls'], 0)
        group['highest', 'restricted']['result']['after'][1]['content'] = FIRST
        with self.assertRaisesRegex(ValueError, 'restricted evidence visible'):
            score.check_pair(group['highest', 'cheap'], group['highest', 'restricted'])

        ab.solve(Namespace(root=args.source, binary=args.binary), ReadTwice(), (task, 'early', 0, 'highest'))
        old = args.source / 'runs' / f'{task}-early-0-highest' / 'patch.diff'
        self.assertEqual(ab.digest(old), group['highest', 'cheap']['patch'])
