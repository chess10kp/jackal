#!/usr/bin/env python3
"""Replay OMP assistant pricing offline. No prompt text is printed.

Pass JSONL files and optional --start timestamps (exact tool-result timestamps).
Without --start, select segments with >=20 calls after the first successful
edit/write per user message. URI writes can start a window but never Prewalk.
Each segment starts independently with its recorded warm prefix. Fixed calls,
outputs and tool choices: this estimates spend, not quality or actual savings.
--experiments adds one-shot handoff caps, a private worker per segment,
and expected costs under hypothetical rework and frontier recovery rates.
"""
import argparse
import json
import math
from collections import Counter
from pathlib import Path


def segments(path):
    paths = {}
    segment = None
    with path.open() as stream:
        for line in stream:
            event = json.loads(line)
            msg = event.get('message', {})
            role = msg.get('role')
            if role == 'user':
                segment = None
            if role == 'assistant':
                tools = set()
                for block in msg.get('content', []):
                    if isinstance(block, dict) and block.get('type') == 'toolCall':
                        tools.add(block['name'])
                        if block['name'] == 'write':
                            paths[block['id']] = block['arguments'].get('path', '')
                if segment is not None and msg.get('usage'):
                    segment.append((msg['usage'], edited, bool(tools) and tools <= {'read', 'bash', 'wait'}))
            if role != 'toolResult' or msg.get('isError') or msg.get('toolName') not in ('edit', 'write'):
                continue
            if segment is None:
                segment = []
                edited = False
                yield event['timestamp'], segment
            dest = paths.get(msg.get('toolCallId'), '')
            if msg['toolName'] == 'edit' or (dest and '://' not in dest):
                edited = True


def rates(trace):
    # Infer dollars per token only for constant-price traces.
    prices = {}
    for usage, _, _ in trace:
        for key in ('input', 'cacheRead', 'cacheWrite', 'output'):
            if usage[key]:
                rate = usage['cost'][key] / usage[key]
                if not math.isclose(prices.setdefault(key, rate), rate):
                    raise ValueError('Mixed rates: split this trace by model or price tier')
    cold = prices.get('cacheWrite') or prices['input']
    return prices['cacheRead'], cold, prices['output']


def replay(trace, policy, ratio, summary):
    read, cold, output = rates(trace)
    # removed = original prefix tokens replaced by a summary and retained tail.
    removed = 0
    warm = {False: 0, True: 0}
    last_role = False
    previous = None
    result = Counter()
    for usage, edited, worker in trace:
        cost = usage['cost']
        cached = usage['cacheRead']
        fresh = usage['input'] + usage['cacheWrite']
        size = cached + fresh
        if previous is None:
            # The lead owns the starting prefix even if a worker goes first.
            warm[False] = cached
        # A recorded context reset supersedes any prior synthetic compaction.
        if previous is not None and (cached < removed or not cached or size < previous):
            removed = 0
            warm = {False: 0, True: 0}
            last_role = False
        previous = size
        cheap = (policy == 'prewalk' and edited) or (policy == 'fusion' and worker)
        factor = ratio if cheap else 1
        live = size - removed
        charge = cost['input'] + cost['cacheWrite'] + cost['output']
        if isinstance(policy, int) and live > policy:
            # Summarize the full live input on the lead, then cold-load half
            # the budget (including summary) on the next inference.
            result['summary'] += charge - cost['output'] + (cached - removed) * read + summary * output
            result['compactions'] += 1
            live = policy // 2
            removed = size - live
            charge = live * cold + cost['output']
        else:
            # Two persistent caches for synchronized histories. When a role
            # returns it pays cold rates only for the missing prefix suffix.
            prefix = cached - removed
            hit = prefix if cheap == last_role else min(prefix, warm[cheap])
            charge += hit * read + (prefix - hit) * cold
            result['rewarm'] += (prefix - hit) * (cold - read) * factor
        if cheap:
            result['routed'] += 1
        result['inference'] += factor * charge
        warm[cheap] = live + usage['output']
        last_role = cheap
    result['total'] = result['inference'] + result['summary']
    return result


def handoff(trace, ratio, summary, cap):
    """Summarize once at transfer, retaining the newest context up to cap."""
    read, cold, output = rates(trace)
    result = Counter()
    removed = 0
    switched = False
    previous = 0
    for usage, edited, _ in trace:
        cost = usage['cost']
        cached = usage['cacheRead']
        size = cached + usage['input'] + usage['cacheWrite']
        if not edited:
            result['lead'] += cost['total']
            continue
        if not switched:
            switched = True
            if cap and size > cap:
                result['lead'] += cost['total'] - cost['output'] + summary * output
                removed = size - cap
                charge = cap * cold + cost['output']
                result['summaries'] += 1
            else:
                charge = cost['total'] + cached * (cold - read)
        else:
            if cached < removed or size < previous:
                removed = 0
            charge = cost['total'] - removed * read
        previous = size
        result['worker'] += ratio * charge
        result['generation'] += ratio * cost['output']
    return result


def sidekick(trace, ratio, brief, report, duplicate):
    """Assign consecutive eligible calls together. Tool results arrive one
    call later, so credit each fresh payload to the previous caller. Keep
    independent warm histories; restart both on recorded prefix resets.
    """
    read, cold, output = rates(trace)
    result = Counter()
    contexts = [0, 0]
    previous = 0
    owner = False

    def bill(worker, new, generated):
        factor = ratio if worker else 1
        result['worker' if worker else 'lead'] += factor * (
            contexts[worker] * read + new * cold + generated * output)
        if worker:
            result['generation'] += factor * generated * output
        contexts[worker] += new + generated

    for usage, _, worker in trace:
        cached = usage['cacheRead']
        fresh = usage['input'] + usage['cacheWrite']
        size = cached + fresh
        if not previous or not cached or size < previous:
            contexts = [cached, 0]
            owner = False
        previous = size
        if worker != owner:
            if worker:
                bill(False, fresh, brief)
                fresh = brief + duplicate
                result['delegations'] += 1
            else:
                bill(True, fresh, report)
                fresh = report
        bill(worker, fresh, usage['output'])
        owner = worker
    if owner:
        bill(True, 0, report)
        bill(False, report, 0)
    return result


def experiments(traces, ratio, summary):
    # Extra calls repeat average worker spend. Longer answers scale generation
    # separately. A failed attempt incurs a full frontier rerun; 90% of those
    # recover. This is sensitivity analysis, not a measured probability.
    scenarios = [('ideal', 0, 0, 0), ('moderate', .25, .2, .1), ('heavy', .5, .5, .3)]
    baseline = sum(u['cost']['total'] for trace in traces for u, _, _ in trace)
    print('policy lead worker transfers/summaries ideal moderate heavy (USD per equivalent accepted batch)')
    def show(name, results):
        totals = sum(results, Counter())
        values = []
        for _, calls, longer, fail in scenarios:
            attempt = totals['lead'] + (1 + calls) * (totals['worker'] + longer * totals['generation'])
            values.append((attempt + fail * baseline) / (1 - .1 * fail))
        print(name, f"{totals['lead']:.3f} {totals['worker']:.3f}",
              totals['summaries'] + totals['delegations'], *(f'{v:.3f}' for v in values))

    for cap in (0, 16000, 32000, 64000):
        show(f'handoff-{cap or "full"}', (handoff(t, ratio, summary, cap) for t in traces))
    for brief, report, duplicate in ((250, 100, 0), (500, 250, 2000), (1000, 500, 8000)):
        show(f'sidekick-{brief}/{report}/{duplicate}',
             (sidekick(t, ratio, brief, report, duplicate) for t in traces))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('files', type=Path, nargs='+')
    parser.add_argument('--start', action='append', default=[])
    parser.add_argument('--ratio', type=float, default=.2, help='worker price relative to lead')
    parser.add_argument('--summary', type=int, default=2000, help='generated summary tokens')
    parser.add_argument('--experiments', action='store_true')
    args = parser.parse_args()
    if not 0 < args.ratio <= 1 or not 0 < args.summary <= 16000:
        parser.error('ratio must be in (0,1], summary in [1,16000]')
    traces = {}
    for path in args.files:
        traces.update(segments(path))
    starts = args.start or sorted(t for t in traces if len(traces[t]) >= 20)
    if not starts or any(not traces.get(t) for t in starts):
        parser.error('no matching priced segments or missing requested timestamp')
    policies = ['baseline', 32000, 64000, 128000, 256000, 'prewalk', 'fusion']
    totals = {p: Counter() for p in policies}
    print('UTC start                 calls', *(f'{p:>10}' for p in policies))
    for start in starts:
        trace = traces[start]
        values = []
        for policy in policies:
            result = replay(trace, policy, args.ratio, args.summary)
            totals[policy].update(result)
            values.append(result['total'])
        if not math.isclose(values[0], sum(u['cost']['total'] for u, _, _ in trace), abs_tol=1e-6):
            raise ValueError('baseline does not match recorded costs')
        print(start, f'{len(trace):6}', *(f'{v:10.4f}' for v in values))
    for policy, result in totals.items():
        print(policy, ' '.join(f'{k}={v:.4f}' for k, v in result.items()))
    if args.experiments:
        experiments([traces[t] for t in starts], args.ratio, args.summary)


if __name__ == '__main__':
    main()
