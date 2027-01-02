#!/usr/bin/env python3
"""Measure fresh and retained native images with the same model inputs in alternating orders."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from statistics import median, quantiles
from tempfile import TemporaryDirectory
import json
import os
import stat
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'OSDIEvaluationVerification'))
from build import digest, save
from family_identity import check_descriptor, check_images, check_observation, require, select

FAMILIES = ['bsim', 'cmg', 'img', 'soi101']


def summary(values):
    q1, center, q3 = quantiles(values, method='inclusive')
    return dict(q1=q1, median=center, q3=q3)


def identify(directory, libraries):
    """Read artifacts outside the timing interval. No unaccounted staging files may remain."""
    paths = {key: directory / f"osdi-sha256-{fact['sha256']}.osdi" for key, fact in libraries.items()}
    require(set(directory.iterdir()) == set(paths.values()), 'Incomplete image set or staging residue')
    identities = {}
    for key, path in paths.items():
        info = path.lstat()
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.geteuid() and not info.st_mode & 0o222
                and digest(path) == libraries[key]['sha256'], f'{key}: invalid kept image')
        identities[key] = [info.st_dev, info.st_ino, info.st_mtime_ns, info.st_ctime_ns]
    return identities


def run(command):
    start = time.monotonic_ns()
    result = subprocess.run(command, capture_output=True, timeout=15)
    elapsed = time.monotonic_ns() - start
    require(result.returncode == 0, f'{command}: {result.stderr[:512]}')
    return elapsed, result.stdout


def measure_sdk(args, libraries):
    rows = []
    for pair in range(args.pairs):
        for key, fact in libraries.items():
            for label in (['baseline', 'candidate'] if pair % 2 == 0 else ['candidate', 'baseline']):
                with TemporaryDirectory(dir=args.output) as folder:
                    directory = Path(folder)
                    command = [getattr(args, label), '--preparation-kept', fact['path'], directory]
                    for phase in ['create', 'reuse']:
                        elapsed, raw = run(command)
                        sample = json.loads(raw)
                        check_observation(fact, sample)
                        require(len(sample['repeatedPreparationNS']) == 31 and sample['preparationAllocations'] > 0,
                                f'{key}: incomplete preparation')
                        current = identify(directory, {key: fact})
                        if phase == 'create':
                            identity = current
                        else:
                            require(current == identity, f'{key}: kept image changed')
                        rows.append(dict(pair=pair, family=key, build=label, phase=phase, elapsedNS=elapsed,
                                         file=current[key], sample=sample))
    return rows


def load_requests(root, libraries):
    """Use the first DC input per family. Recompute the reference report in every pair."""
    requests = {}
    for key, fact in libraries.items():
        folder = root / ('families-' + key)
        checks = json.loads((folder / 'verification.json').read_bytes())['checks']
        first = next(c for c in checks if c['context']['mode'] == 'dc')
        path = folder / (first['caseID'] + '-dc-0-request.json')
        req = json.loads(path.read_bytes())
        require(digest(path) == first['requestSHA256'] and req['expectedSHA256'] == fact['sha256']
                and req['libraryPath'] == fact['path'] and req['descriptorIndex'] == 0
                and req['operation'] == 'evaluate', f'{key}: inconsistent request')
        requests[key] = (path, first['requestSHA256'])
    return requests


def measure_cli(args, libraries):
    requests = load_requests(args.inputs, libraries)
    rows = []
    with ThreadPoolExecutor(max_workers=len(libraries)) as pool:
        for pair in range(args.pairs):
            scores = {}
            orders = ['private', 'serial', 'parallelPrivate', 'parallel']
            for mode in orders[::1 if pair % 2 == 0 else -1]:
                concurrent = mode.startswith('parallel')
                private = mode in ('private', 'parallelPrivate')
                with TemporaryDirectory(dir=args.output) as folder:
                    root = Path(folder)
                    images = root / 'images'
                    images.mkdir(mode=0o700)
                    for phase in (['private'] if private else ['create', 'reuse']):
                        prefix = mode + '-' + phase
                        storage = [] if private else ['--image-directory', images]
                        outputs = {k: root / f'{prefix}-{k}.json' for k in libraries}
                        commands = [[args.cli, 'evaluate', '--request', requests[k][0],
                                     '--output', outputs[k], *storage] for k in libraries]
                        start = time.monotonic_ns()
                        results = list((pool.map if concurrent else map)(run, commands))
                        elapsed = time.monotonic_ns() - start
                        # No command from this group is still running during validation.
                        scores[prefix] = {k: digest(path) for k, path in outputs.items()}
                        for k, path in outputs.items():
                            report = json.loads(path.read_bytes())
                            require(report['succeeded'] and report['requestBinding']['sha256'] == requests[k][1]
                                    and report['artifactBinding']['sha256'] == libraries[k]['sha256'], k)
                            check_descriptor(libraries[k], report['descriptor']['name'], report['descriptor']['index'])
                        current = {} if private else identify(images, libraries)
                        if phase == 'create':
                            identity = current
                        elif phase == 'reuse':
                            require(current == identity, 'Replaced image during reuse')
                        rows.append(dict(pair=pair, mode=mode, phase=phase, elapsedNS=elapsed, files=current,
                                         reportSHA256=scores[prefix], processNS=dict(zip(libraries, [s for s, _ in results]))))
            require(all(r == scores['private-private'] for r in scores.values()), 'Report changed with storage policy')
    return rows


def compare(args):
    args.output.mkdir(parents=True, exist_ok=False)
    paths = dict(manifest=args.manifest, tool=Path(__file__))
    if args.cli:
        require(args.inputs and not args.baseline and not args.candidate, 'Choose the CLI or SDK experiment')
        paths['cli'] = args.cli
    else:
        require(args.baseline and args.candidate, 'Both SDK probes are required')
        paths.update(baseline=args.baseline, candidate=args.candidate)
    pins = {k: digest(v) for k, v in paths.items()}
    libraries = select(json.loads(args.manifest.read_bytes())['libraries'], FAMILIES)
    load = os.getloadavg()
    rows = measure_cli(args, libraries) if args.cli else measure_sdk(args, libraries)
    check_images(libraries)
    require(pins == {k: digest(v) for k, v in paths.items()}, 'Changed measurement inputs')
    stats = {}
    if args.cli:
        for row in rows:
            label = row['mode'] + '-' + row['phase']
            for k, value in dict(total=row['elapsedNS'], **row['processNS']).items():
                stats.setdefault(label + '/' + k, []).append(value)
    else:
        for r in rows:
            for k in ['verifiedLoadNS', 'loadNS', 'throughFirstEvaluationNS']:
                stats.setdefault('/'.join([r['build'], r['phase'], r['family'], k]), []).append(r['sample'][k])
    require(all(len(values) == args.pairs for values in stats.values()), 'Incomplete comparison')
    save(args.output / 'images.json', dict(schema='osdi.image-comparison.v1', pairs=args.pairs,
         identities=pins, libraries=libraries, loadBefore=load, loadAfter=os.getloadavg(),
         summaryNS={k: summary(v) for k, v in stats.items()}, samples=rows))
    for k, v in stats.items():
        if k.endswith(('total', 'verifiedLoadNS')):
            print(k, round(median(v) / 1e6, 3), 'ms')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ['manifest', 'output', 'baseline', 'candidate', 'cli', 'inputs']:
        parser.add_argument('--' + name, type=lambda v: Path(v).absolute(), required=name in ('manifest', 'output'))
    parser.add_argument('--pairs', type=int, choices=range(4, 65, 2), default=16)
    compare(parser.parse_args())
