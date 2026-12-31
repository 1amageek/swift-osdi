#!/usr/bin/env python3
"""Decide from actual compiled models whether the current commit can be released.

The gate builds every program itself from the clean commit and runs every check itself. It accepts
no earlier receipt, so a result of another commit or program cannot pass."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
import re
import signal
import subprocess
import sys

from build import digest, save
from family_identity import check_images, require, select

ROOT = Path(__file__).resolve().parents[2]
TOOLS = ROOT / 'Tools'
FAMILIES = ['bsim', 'cmg', 'img', 'soi101']


def command(label, arguments, output, seconds, cwd=ROOT):
    """Run one command, keep its complete output, and fail the gate if it fails.

    A timeout or an interruption ends the whole process group."""
    with open(output / f'{label}.log', 'w') as log:
        process = subprocess.Popen([str(item) for item in arguments], stdout=log, stderr=subprocess.STDOUT,
                                   cwd=cwd, start_new_session=True)
        try:
            code = process.wait(timeout=seconds)
        except BaseException:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait(timeout=5)
            raise
    require(code == 0, f'{label} failed with status {code}: {output / label}.log')


def text(*arguments):
    return subprocess.run(arguments, check=True, capture_output=True, text=True, cwd=ROOT, timeout=60).stdout


def clean_commit():
    changes = text('git', 'status', '--porcelain')
    require(not changes, f'The checkout has changes:\n{changes}')
    return text('git', 'rev-parse', 'HEAD').strip()


def check_symbols(libraries):
    """Every OSDI symbol that a real model exports must have a class in the coverage table."""
    table = json.loads((ROOT / 'Sources/COSDI/ABI/Coverage.json').read_text())
    known = {entry['item'].removeprefix('symbol ') for entry in table if entry['item'].startswith('symbol ')}
    exported = {}
    for identifier, fact in libraries.items():
        names = re.findall(r' _(osdi\w*)$', text('nm', '-gU', fact['path']), re.MULTILINE | re.IGNORECASE)
        require(names, f'{identifier}: no OSDI symbol was found')
        require(set(names) <= known, f'{identifier}: unclassified symbols {sorted(set(names) - known)}')
        exported[identifier] = sorted(set(names))
    return exported


def main(args):
    commit = clean_commit()
    args.output.mkdir(parents=True, exist_ok=False)
    manifest_digest = digest(args.manifest)
    manifest = json.loads(args.manifest.read_text())
    libraries = select(manifest['libraries'], FAMILIES)
    symbols = check_symbols(libraries)

    cli_build, probe_build = args.scratch / 'cli', args.scratch / 'probe'
    oracle = args.output / 'oracle'
    command('build-cli', [args.swift, 'build', '-c', 'release', '--product', 'osdi', '--scratch-path', cli_build],
            args.output, 1_200)
    command('build-probe', [args.swift, 'build', '-c', 'release', '--scratch-path', probe_build],
            args.output, 1_200, TOOLS / 'OSDIPerformanceVerification')
    command('build-oracle', ['/usr/bin/clang', '-std=c11', '-Wall', '-Wextra', '-Werror',
                             TOOLS / 'OSDIEvaluationVerification/oracle.c', '-o', oracle], args.output, 60)
    cli, probe = args.output / 'osdi', args.output / 'PerformanceProbe'
    for destination, build, package in [(cli, cli_build, ROOT), (probe, probe_build, TOOLS / 'OSDIPerformanceVerification')]:
        directory = subprocess.run([str(args.swift), 'build', '-c', 'release', '--scratch-path', str(build), '--show-bin-path'],
                                   check=True, capture_output=True, text=True, cwd=package, timeout=120).stdout.strip()
        # The checks run exactly the copied programs, whose digests the receipt records.
        destination.write_bytes((Path(directory) / destination.name).read_bytes())
        destination.chmod(0o755)

    shared = ['--manifest', args.manifest, '--cli', cli, '--oracle', oracle]
    checks = {f'families-{identifier}': [TOOLS / 'OSDIEvaluationVerification/verify_families.py', *shared,
                                         '--library-ids', identifier] for identifier in FAMILIES}
    checks['capabilities'] = [TOOLS / 'OSDIEvaluationVerification/verify_capabilities.py', *shared,
                              '--compiler', args.compiler, '--library-ids', *FAMILIES]
    checks['performance'] = [TOOLS / 'OSDIPerformanceVerification/verify_performance.py', '--manifest', args.manifest,
                             '--probe', probe, '--library-ids', *FAMILIES]

    def check(label):
        command(label, [sys.executable, *checks[label], '--output', args.output / label], args.output, 900)

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(check, [label for label in checks if label != 'performance']))
    check('performance')  # Other work would disturb the measurement.

    results = {}
    for label in checks:
        receipt = args.output / label / 'verification.json'
        value = json.loads(receipt.read_text())
        require(value['status'] == 'passed', f'{label}: status {value["status"]}')
        require(value['manifestSHA256'] == manifest_digest, f'{label}: manifest changed')
        require(value.get('rejectedRawNoiseCount', 0) == 0, f'{label}: a model gave nonfinite noise')
        results[label] = {'receiptSHA256': digest(receipt), 'schema': value['schema']}
    performance = json.loads((args.output / 'performance/verification.json').read_text())
    check_images(libraries)
    require(digest(args.manifest) == manifest_digest, 'Manifest changed during qualification')
    require(clean_commit() == commit, 'The commit changed while the gate ran')
    save(args.output / 'release-gate.json', {
        'schema': 'osdi.release-gate.v1', 'status': 'passed', 'sourceCommit': commit,
        'swiftVersion': subprocess.run([str(args.swift), '--version'], check=True, capture_output=True, text=True,
                                       timeout=60).stdout.strip().splitlines()[0],
        'compilerSHA256': digest(args.compiler), 'manifestSHA256': manifest_digest,
        'cliSHA256': digest(cli), 'oracleSHA256': digest(oracle), 'probeSHA256': digest(probe),
        'toolSHA256': digest(__file__), 'models': {name: fact['sha256'] for name, fact in libraries.items()},
        'exportedSymbols': symbols, 'checks': results,
        'addedNanoseconds': {item['id']: item['medianAddedNanoseconds'] for item in performance['families']},
        'scope': 'Actual-model checks of this commit on this host. Swift tests, sanitizers and the consumer check are separate conditions.'})
    print(json.dumps({'status': 'passed', 'sourceCommit': commit, 'receipt': str(args.output / 'release-gate.json')}))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name, purpose in [('--manifest', 'the manifest of the four compiled families'),
                          ('--compiler', 'the pinned OpenVAF-Reloaded program'), ('--swift', 'the pinned Swift program'),
                          ('--scratch', 'the directory for reusable builds'), ('--output', 'a new directory for the evidence')]:
        # The Swift driver selects its tool from the name of the link, so the links stay unresolved.
        parser.add_argument(name, type=lambda value: Path(value).absolute(), required=True, help=purpose)
    main(parser.parse_args())
