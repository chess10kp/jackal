"""Offline Jackal context experiments. See CONTEXT-EXPERIMENTS.md for input contracts."""
import argparse
import csv
import hashlib
import json
import random
import re
from collections import defaultdict
from pathlib import Path
from statistics import mean

HERE = Path(__file__).resolve().parent
ARCHIVE = HERE.parent / 'CONTEXT-RESULTS.json'
BASELINE = HERE / 'swe_context_results.csv'


def summarize(rows):
    # Average retries within issues before resampling: busy issues get one vote.
    groups = defaultdict(list)
    for issue, control, treatment in rows:
        if not (0 <= control <= 1 and 0 <= treatment <= 1):
            raise ValueError(f'invalid score for {issue}')
        groups[issue].append((control, treatment))
    if not groups:
        raise ValueError('no eligible paired observations')
    pairs = [(mean(a), mean(b)) for a, b in (zip(*g) for g in groups.values())]
    delta = [b - a for a, b in pairs]
    rng = random.Random(42)
    n = len(delta)
    samples = sorted(sum(rng.choices(delta, k=n)) / n for _ in range(2000))
    return dict(issues=n, observations=sum(map(len, groups.values())),
                control_mean=mean(a for a, _ in pairs), treatment_mean=mean(b for _, b in pairs),
                delta=mean(delta), bootstrap95=[samples[49], samples[1949]] if n > 1 else None,
                issue_scores=dict(zip(groups, pairs)))


def verification(tracks):
    for r in tracks['verifier']['evidence']['corroboration']['rows']:
        if r['history'] >= 2 and r['n_singly'] and r['failed'] is not None:
            yield r['issue'], r['fail_singly'] / r['n_singly'], r['failed']


def retrieval(tracks):
    ranks = tracks['read']['evidence']['17']['per_issue_ranks']
    for issue, r in ranks.items():
        yield issue, int(1 <= r['issue_repo'] <= 5), int(1 <= r['hyde_repo'] <= 5)


def baseline(text, control, treatment):
    arms = {control: {}, treatment: {}}
    if len(arms) != 2:
        raise ValueError('choose two different comparisons')
    for row in csv.DictReader(text.splitlines()):
        arm = row['comparison']
        if arm in arms:
            issue = row['instance_id']
            if issue in arms[arm]:
                raise ValueError(f'duplicate {arm} row for {issue}')
            arms[arm][issue] = row
    shared = sorted(arms[control].keys() & arms[treatment].keys())
    report = summarize((i, int(arms[control][i]['passed']), int(arms[treatment][i]['passed']))
                       for i in shared)
    for name, rows in arms.items():
        cost = sum(float(rows[i]['estimated_usd']) for i in shared)
        passed = sum(int(rows[i]['passed']) for i in shared)
        report[name] = dict(unpaired=len(rows) - len(shared), passed=passed,
                            estimated_usd=cost, usd_per_pass=cost / passed if passed else None)
    return report


SUMMARY = re.compile(r'^(?:\d+ (?:passed|failed|errors?|skipped|xfailed|xpassed|warnings?)(?:, )?)+ in [\d.]+s$|^FAILED \(.*\)$|^OK(?: \(.*\))?$')
FAILURE = re.compile(r'^(?:FAILED |ERROR |FAIL: |ERROR: |E +|AssertionError)')


def receipt(output, budget, encode):
    summaries, failures = [], []
    for line in output.splitlines():
        line = line.strip(' =')
        if SUMMARY.fullmatch(line):
            summaries.append(line)
        elif FAILURE.match(line):
            failures.append(line)
    # Ambiguous nested runner results stay raw. Never interpret shell success as a pass.
    if len(summaries) != 1:
        return encode(output)[-budget:]
    prefix = '\n'.join(dict.fromkeys(summaries + failures)) + '\n'
    selected = encode(prefix)[:budget]
    if len(selected) < budget:
        selected += encode(output)[-(budget - len(selected)):]
    return selected


def receipts(text, budget):
    import tiktoken
    codec = tiktoken.get_encoding('o200k_base')
    encode = codec.encode_ordinary
    for line in text.splitlines():
        r = json.loads(line)
        output = r['output']
        tokens = encode(output)
        if len(tokens) <= budget:
            continue
        summary, ids = r['summary'], r['failed_ids']
        if not summary or not ids or summary not in output or not all(i and i in output for i in ids):
            raise ValueError(f'invalid failure labels for {r["issue"]}')

        def hit(excerpt):
            body = codec.decode(excerpt)
            return int(summary in body and any(i in body for i in ids))

        yield r['issue'], hit(tokens[-budget:]), hit(receipt(output, budget, encode))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='experiment', required=True)
    base = commands.add_parser('baseline')
    base.add_argument('control')
    base.add_argument('treatment')
    base.add_argument('--input', type=Path, default=BASELINE)
    for name in ('E04', 'E07'):
        commands.add_parser(name).add_argument('--input', type=Path, default=ARCHIVE)
    logs = commands.add_parser('E01')
    logs.add_argument('--input', type=Path, required=True)
    logs.add_argument('--tokens', type=int, default=256)
    args = parser.parse_args()
    data = args.input.read_bytes()
    if args.experiment == 'baseline':
        report = baseline(data.decode(), args.control, args.treatment)
    elif args.experiment == 'E01':
        if args.tokens < 1:
            parser.error('token budget must be positive')
        report = summarize(receipts(data.decode(), args.tokens))
    else:
        adapter = verification if args.experiment == 'E04' else retrieval
        report = summarize(adapter(json.loads(data)['tracks']))
    print(json.dumps(dict(config=vars(args), input_sha256=hashlib.sha256(data).hexdigest(),
                          runner_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
                          results=report), default=str, indent=2))


if __name__ == '__main__':
    main()
