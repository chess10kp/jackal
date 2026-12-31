"""Run with python3 -m unittest discover -s scripts -p 'test_ablation*.py'."""
import json
import random
import tempfile
import unittest
from pathlib import Path

from ablation import HERE, Jackal, eligible, intervention, observations, patch, project, tool_packet
from session_bench import apply_candidate


class ForkTest(unittest.TestCase):
    def test_previously_seen_only_and_all_five_arms(self):
        binary = HERE.parent / 'app/.jac/bin/ablation'
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            (work / 'source').write_text('frozen')
            with Jackal(binary, work, True) as loop:
                initial = loop.exchange(dict(task='inspect', iterations=4))
                self.assertEqual([t['function']['name'] for t in initial['tools']], ['run_command'])
                loop.exchange(tool_packet(['yes sample | head -500', 'yes other | head -500', 'cat source'], 0))
                request = project(loop.exchange(tool_packet(['yes new | head -500', 'echo bad >source'], 3)), 0, 256)
                self.assertNotEqual(observations(request['messages'])[-1]['content'][:6], 'exit=0')
            candidates = eligible(request['messages'])
            self.assertEqual([r['id'] for r in candidates], ['o1', 'o2'])
            self.assertEqual(candidates[0]['tokens'], candidates[1]['tokens'])
            state = dict(request=request, observations=[dict(c, rank=2-i) for i, c in enumerate(candidates)])
            original = json.dumps(state)
            for arm, target in [('highest', 'o2'), ('lowest', 'o1'), ('oldest', 'o1'), ('random', 'o2'), ('full', None)]:
                messages, removed = intervention(state, arm, random.Random(0))
                self.assertEqual(removed and removed['id'], target)
                with Jackal(binary, work, True) as loop:
                    restored = loop.exchange(dict(messages=messages, iterations=3))
                    self.assertEqual(restored, dict(request, messages=messages))
                    next_call = loop.exchange(tool_packet(['cat source'], 5))
                    rows = observations(next_call['messages'])
                    self.assertEqual(rows[-1]['content'], 'exit=0\nfrozen')
                    self.assertEqual([r['id'] for r in rows if r['content'] == '[output evicted]'],
                                     [target] if target else [])
                    self.assertEqual(loop.exchange(dict(content='done')), {'answer': 'done'})
                self.assertEqual(original, json.dumps(state))

    def test_production_diff_includes_new_file_and_rejects_links(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            for directory in ('a', 'b'):
                (work / directory / 'scope').mkdir(parents=True)
                (work / directory / 'scope/old.jac').write_text(directory)
            added = work / 'b/scope/new.py'
            added.write_text('x = 1\n')
            apply_candidate(work / 'a', 'scope', patch(work))
            self.assertEqual((work / 'a/scope/new.py').read_text(), 'x = 1\n')
            self.assertEqual((work / 'a/scope/old.jac').read_text(), 'b')
            (work / 'b/scope/link').symlink_to(added)
            with self.assertRaises(ValueError):
                patch(work)
