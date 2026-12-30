#!/usr/bin/env python3
"""Compare two Release builds of the same Swift probe on four verified images."""
from argparse import ArgumentParser
from pathlib import Path
from statistics import median, quantiles
import json
import os
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'OSDIEvaluationVerification'))
from build import digest, run, save
from verify_families import require


def summarize(samples):
    fields = ['referenceNS', 'verifiedLoadNS', 'loadNS', 'firstPreparationNS', 'firstEvaluationNS', 'throughFirstEvaluationNS',
              'firstCloseNS', 'repeatedPreparationNS', 'preparationAllocations']
    summary = {}
    for field in fields:
        values = [sample[field] for sample in samples]
        if field == 'repeatedPreparationNS':
            values = [median(series) for series in values]
        q1, center, q3 = quantiles(values, n=4, method='inclusive')
        summary[field] = {'median': center, 'q1': q1, 'q3': q3}
    return summary


def compare(args):
    args.output.mkdir(parents=True, exist_ok=False)
    libraries = {entry['id']: entry for entry in json.loads(args.manifest.read_text())['libraries']}
    probes = {'baseline': args.baseline, 'candidate': args.candidate}
    identities = {label: digest(path) for label, path in probes.items()}
    families = ['bsim', 'cmg', 'img', 'soi101']
    reports = {family: {label: [] for label in probes} for family in families}
    receipts, failures = [], []
    for family in families:
        require(digest(libraries[family]['path']) == libraries[family]['sha256'], f'{family}: image mismatch')
    load = os.getloadavg()
    for pair in range(args.pairs):
        for family in families:
            for label in (list(probes) if pair % 2 == 0 else list(reversed(probes))):
                command = [probes[label], '--preparation', libraries[family]['path']]
                record = json.loads(run(command, args.output, f'{family}-{pair}-{label}', receipts))
                require(len(record['repeatedPreparationNS']) == 31 and record['preparationAllocations'] > 0,
                        f'{family}: missing preparations or allocation control')
                reports[family][label].append(record)
    results = {}
    for family, reports_by_label in reports.items():
        require(digest(libraries[family]['path']) == libraries[family]['sha256'], f'{family}: image changed')
        descriptors = {(item['descriptor'], item['parameterCount'])
                       for samples in reports_by_label.values() for item in samples}
        require(len(descriptors) == 1, f'{family}: inconsistent descriptor')
        summary = {label: summarize(samples) for label, samples in reports_by_label.items()}
        if summary['candidate']['repeatedPreparationNS']['median'] >= summary['baseline']['repeatedPreparationNS']['median']:
            failures.append(f'{family}: repeated preparation did not improve')
        results[family] = {'imageSHA256': libraries[family]['sha256'], 'descriptorAndCount': descriptors.pop(),
                           'summary': summary, 'reports': reports_by_label}
        print(family, {field: [summary[label][field]['median'] for label in probes] for field in summary['baseline']})
    require(all(digest(path) == identities[label] for label, path in probes.items()), 'Probe changed')
    save(args.output / 'comparison.json', {
        'schema': 'osdi.preparation-comparison.v1', 'status': 'failed' if failures else 'passed',
        'loadAverageBefore': load, 'loadAverageAfter': os.getloadavg(), 'pairs': args.pairs,
        'manifestSHA256': digest(args.manifest), 'toolSHA256': digest(__file__), 'probeSHA256': identities,
        'families': results, 'commands': receipts, 'failures': failures})
    return not failures


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for option in ['--baseline', '--candidate', '--manifest', '--output']:
        parser.add_argument(option, type=lambda value: Path(value).resolve(), required=True)
    parser.add_argument('--pairs', type=int, choices=range(4, 33, 2), default=12)
    sys.exit(0 if compare(parser.parse_args()) else 1)
