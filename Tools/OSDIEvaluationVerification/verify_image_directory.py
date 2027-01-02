#!/usr/bin/env python3
"""Check the real CLI storage policy with ordinary and qualified precision requests."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from shutil import copyfile
from tempfile import TemporaryDirectory
import json

from build import digest, run, save
from family_identity import require


def verify(args):
    out = args.output
    out.mkdir(parents=True, exist_ok=False)
    receipts = []
    pins = {name: digest(path) for name, path in vars(args).items() if name != 'output'}

    def invoke(label, operation, request, directory, expected=0, destination=None):
        report = destination or out / (label + '.json')
        mode = ['--image-directory', directory] if directory else []
        run([args.cli, operation, '--request', request, '--output', report, *mode], out, label, receipts, expected)
        if expected == 0:
            require(json.loads(report.read_bytes())['succeeded'], label)
        return report

    with TemporaryDirectory(dir=out) as folder:
        root = Path(folder)
        images = root / 'images'
        images.mkdir(mode=0o700)
        point = json.loads(args.point.read_bytes())
        source = root / 'model.osdi'
        point_source = Path(point['libraryPath'])
        copyfile(point_source, source)
        identity = point['expectedSHA256']
        require(digest(source) == identity, 'Wrong model')
        point['libraryPath'] = str(source)
        request = root / 'evaluate.json'
        save(request, point)
        private = invoke('private', 'evaluate', request, None)
        inspect = root / 'inspect.json'
        save(inspect, dict(schemaVersion=2, **{key: point[key] for key in
             ['libraryPath', 'expectedSHA256', 'expectedByteCount', 'limits', 'readBudget']}))
        with ThreadPoolExecutor(4) as pool:
            reports = list(pool.map(lambda i: invoke(f'publisher-{i}', 'inspect', inspect, images), range(4)))
        require(len({digest(path) for path in reports}) == 1, 'Concurrent inspection mismatch')
        kept = images / f'osdi-sha256-{identity}.osdi'
        inode = kept.stat().st_ino
        require(list(images.iterdir()) == [kept] and digest(kept) == identity, 'Unexpected retained bytes')
        for i in range(2):
            retained = invoke(f'reuse-{i}', 'evaluate', request, images)
            require(digest(retained) == digest(private) and inode == kept.stat().st_ino, 'Reuse mismatch')
        alias = root / 'alias'
        alias.symlink_to(images)
        invoke('alias', 'evaluate', request, alias, 1)
        invoke('collision', 'inspect', inspect, images, 1, kept)
        require(digest(kept) == identity and inode == kept.stat().st_ino, 'Overwritten image')
        images.chmod(0o755)
        invoke('permissions', 'evaluate', request, images, 1)
        images.chmod(0o700)
        damaged = bytearray(source.read_bytes())
        damaged[-1] ^= 1
        source.write_bytes(damaged)
        invoke('source-change', 'evaluate', request, images, 1)
        require(digest(kept) == identity, 'Repaired source from kept copy')
        copyfile(point_source, source)
        require(digest(point_source) == identity, 'Changed reference')
        kept.chmod(0o600)
        kept.write_bytes(damaged)
        kept.chmod(0o500)
        refused = invoke('image-change', 'evaluate', request, images, 1)
        require(not json.loads(refused.read_bytes())['succeeded'] and kept.read_bytes() == damaged,
                'Corruption was accepted or silently repaired')

        policy = json.loads(args.precision.read_bytes())
        storage = root / 'precision'
        storage.mkdir(mode=0o700)
        policy['stagingParentDirectory'] = str(storage)
        precision = root / 'precision.json'
        save(precision, policy)
        baseline = invoke('precision-private', 'precision', precision, None)
        require(not list(storage.iterdir()), 'Private precision staging survived close')
        invoke('precision-conflict', 'precision', precision, images, 1)
        for phase in ['create', 'reuse']:
            actual = invoke('precision-' + phase, 'precision', precision, storage)
            require(digest(actual) == digest(baseline), 'Precision observation changed')
            model, = storage.iterdir()
            require(digest(model) == policy['model']['expectedSHA256'], 'Unexpected model or worker residue')
    require(pins == {name: digest(path) for name, path in vars(args).items() if name != 'output'}, 'Inputs changed')
    save(out / 'verification.json', dict(status='passed', inputs=pins, commands=receipts, toolSHA256=digest(__file__)))
    print('Image publication, command bindings, refusal and precision isolation passed')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for arg in ['cli', 'point', 'precision', 'output']:
        parser.add_argument('--' + arg, type=lambda path: Path(path).absolute(), required=True)
    verify(parser.parse_args())
