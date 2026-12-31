#!/usr/bin/env python3
"""Verify the time and the allocations that the SDK adds to one evaluation of each model family."""
from argparse import ArgumentParser
from pathlib import Path
from statistics import median
import json
import os
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'OSDIEvaluationVerification'))
from build import digest, run, save
from family_identity import check_images, check_observation, require, select


def verify(args):
    args.output.mkdir(parents=True, exist_ok=False)
    manifest, probe = digest(args.manifest), digest(args.probe)
    libraries = select(json.loads(args.manifest.read_text())['libraries'], args.library_ids)
    paths = [fact['path'] for fact in libraries.values()]
    receipts, reports, load = [], [], os.getloadavg()
    # One process measures all families, so a slow phase of the host changes few of the runs.
    for index in range(args.runs):
        report = json.loads(run([args.probe, *paths], args.output, f'run-{index}', receipts))
        require(len(report) == len(paths), 'Wrong sample count')
        for fact, sample in zip(libraries.values(), report):
            check_observation(fact, sample)
            require(sample['library'] == fact['path'], 'Wrong measured path')
        reports.append(report)
    check_images(libraries)
    require(digest(args.manifest) == manifest and digest(args.probe) == probe, 'Measurement inputs changed')
    families, failures = [], []
    for position, identifier in enumerate(args.library_ids):
        own = [report[position] for report in reports]
        added = [item['addedNanoseconds'] for item in own]
        fact = {'id': identifier, 'descriptor': own[0]['descriptor'], 'librarySHA256': libraries[identifier]['sha256'],
                'medianAddedNanoseconds': median(added), 'addedNanoseconds': added,
                'medianDirectNanoseconds': median(item['directMedianNanoseconds'] for item in own),
                'allocations': max(item['allocations'] for item in own),
                'controlAllocations': min(item['controlAllocations'] for item in own)}
        families.append(fact)
        if fact['medianAddedNanoseconds'] > args.maximum_added_nanoseconds:
            failures.append(f'{identifier}: adds {fact["medianAddedNanoseconds"]:.1f} ns')
        if fact['allocations']:
            failures.append(f'{identifier}: {fact["allocations"]} allocations in 1000 evaluations')
        if fact['controlAllocations'] < 1:
            failures.append(f'{identifier}: the allocation counter missed its control allocation')
    summary = {'schema': 'osdi.performance-qualification.v1', 'status': 'failed' if failures else 'passed',
               'maximumAddedNanoseconds': args.maximum_added_nanoseconds, 'loadAverageBefore': load,
               'loadAverageAfter': os.getloadavg(), 'manifestSHA256': manifest,
               'probeSHA256': probe, 'toolSHA256': digest(__file__),
               'families': families, 'failures': failures, 'commands': receipts}
    save(args.output / 'verification.json', summary)
    print(json.dumps({'status': summary['status'], 'failures': failures,
                      'addedNanoseconds': {item['id']: round(item['medianAddedNanoseconds'], 1) for item in families}}))
    return not failures


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ['--manifest', '--probe', '--output']:
        parser.add_argument(name, type=lambda value: Path(value).resolve(), required=True)
    parser.add_argument('--library-ids', nargs='+', required=True, help='The model families of the manifest to verify')
    parser.add_argument('--runs', type=int, choices=range(3, 32), default=5, metavar='3...31')
    parser.add_argument('--maximum-added-nanoseconds', type=float, default=100.0)
    sys.exit(0 if verify(parser.parse_args()) else 1)
