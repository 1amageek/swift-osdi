#!/usr/bin/env python3
"""Verify persisted ordinary CLI reports against the same exact-artifact direct ABI."""
from argparse import ArgumentParser
from pathlib import Path
import json
import math
import struct

from build import digest, run, save
from family_identity import MODULES, check_descriptor, check_images, require, select


FAMILIES = set(MODULES)
OUTCOMES = {1: 'limited', 4: 'finishRequested', 8: 'stopRequested'}
CONTEXTS = [('dc', 0, 0, None), ('ac', 1, 0, None),
            ('transientInitialization', 3, 0, None), ('transient', 2, 1e-8, None),
            ('noise', 4, 0, 100), ('noise', 4, 0, 1e6)]


def exact(actual, expected, label):
    require(len(actual) == len(expected), f'{label}: dimension mismatch')
    zero_canonicalizations = []
    for index, (a, b) in enumerate(zip(actual, expected)):
        # Point reports use JSON numbers; its encoder canonicalizes signed zero.
        # The precision schema carries explicit bit patterns and has a stronger contract.
        same_bits = struct.pack('!d', a) == struct.pack('!d', b)
        require(math.isfinite(a) and math.isfinite(b) and
                (same_bits or (a == 0 and b == 0)),
                f'{label}[{index}]: {a!r} != {b!r}')
        if not same_bits:
            zero_canonicalizations.append({'field': label, 'index': index})
    return zero_canonicalizations


def jacobian(report):
    """Expand the entries of a report to the matrices of the direct ABI.

    Every position without an entry is zero, so the comparison finds an entry that is absent."""
    entries, count = report['prepared']['jacobianEntries'], len(report['prepared']['topology']['nodes'])
    positions = [(entry['equationNodeIndex'], entry['unknownNodeIndex']) for entry in entries]
    require(positions == sorted(set(positions)), 'Jacobian entries must be unique and in row-major order')
    matrices = {}
    for name, field in [('g', 'conductances'), ('c', 'capacitances')]:
        values = report['evaluation'][field]
        require(len(values) == len(entries), f'{field}: one value for each entry')
        matrices[name] = [0.0] * (count * count)
        for (row, column), value in zip(positions, values):
            matrices[name][row * count + column] = value
    return matrices


def outcome_names(flags):
    """Name the reports of a model; every other flag would be a failure."""
    require(flags & ~sum(OUTCOMES) == 0, f'Unexpected model flags {flags}')
    return [name for bit, name in OUTCOMES.items() if flags & bit]


def check_flags(context, observed, label):
    """Decode the request independently using the OSDI 0.4 header bit assignments."""
    analysis = {'dc': 0x8800, 'ac': 0x1000, 'transient': 0x2000,
                'transientInitialization': 0xe000, 'noise': 0x1410}
    limiting = {'disabled': 0, 'initializing': 0x3c0, 'enabled': 0x1c0}
    expected = 0xf | analysis[context['mode']] | limiting[context.get('limiting', 'disabled')]
    if context.get('operatingPoint', False):
        expected |= 0x20
    if context.get('nodeset', False):
        expected |= 0x10000
    require(type(observed) is int and observed == expected,
            f'{label}: evaluation flags {observed}, expected {expected}')


def same_json(actual, expected):
    """Compare numbers by JSON semantics, without treating booleans as integers."""
    if type(expected) is float or type(expected) is int:
        return type(actual) in (float, int) and actual == expected
    if type(actual) is not type(expected):
        return False
    if isinstance(expected, dict):
        return actual.keys() == expected.keys() and all(same_json(actual[k], v) for k, v in expected.items())
    if isinstance(expected, list):
        return len(actual) == len(expected) and all(same_json(a, b) for a, b in zip(actual, expected))
    return actual == expected


def check_preparation(prepared, reference, label):
    """Reconstruct the complete persisted snapshot from the direct C observer."""
    require(same_json(prepared['diagnostics'], reference['setupDiagnostics']), f'{label}: setup diagnostics')
    require(all((item['level'] & 7) < 4 for item in reference['setupDiagnostics']),
            f'{label}: native setup logged an error')
    require(reference['setupFlags'] & ~12 == 0 and
            prepared['setupOutcomes'] == outcome_names(reference['setupFlags']), f'{label}: setup outcomes')
    native, metadata = reference['parameters'], prepared['parameterMetadata']
    resolved = prepared['resolvedParameters']
    require(len(metadata) == len(native), f'{label}: incomplete metadata')
    cursor = 0
    for index, row in enumerate(native):
        require(row['index'] == index and row['type'] in range(3) and row['kind'] in range(3),
                f'{label}: invalid native metadata at {index}')
        fact = dict(index=index, names=row['names'], description=row['description'], units=row['units'],
                    kind=['model', 'instance', 'operatingPoint'][row['kind']],
                    type=['real', 'integer', 'string'][row['type']], arrayLength=row['arrayLength'])
        require(same_json(metadata[index], fact), f'{label}: metadata {index}')
        if fact['kind'] == 'operatingPoint':
            continue
        for scope in (['model', 'instance'] if fact['kind'] == 'instance' else ['model']):
            expected = dict(parameter=fact, scope=scope, value=row[scope+'Value'], isGiven=row[scope+'Given'])
            require(cursor < len(resolved) and same_json(resolved[cursor], expected),
                    f'{label}: parameter {index} {scope}')
            cursor += 1
    require(cursor == len(resolved), f'{label}: extra resolved parameters')


def verify(args):
    manifest_digest = digest(args.manifest)
    manifest = json.loads(args.manifest.read_bytes())
    identifiers = args.library_ids
    if identifiers is None:
        identifiers = sorted(FAMILIES.intersection(item['id'] for item in manifest['libraries']))
        require({'bsim', 'cmg', 'img', 'soi'}.issubset(identifiers),
                'The default profile requires the four baseline families; select --library-ids for other entries.')
    libraries = select(manifest['libraries'], identifiers)
    storage = ['--image-directory', args.image_directory] if args.image_directory else []
    required_families = set(libraries)
    points = [point for point in manifest['cases']
              if any(device['library'] in required_families for device in point['input']['devices'])]
    require({device['library'] for point in points for device in point['input']['devices']} == required_families,
            'Every advertised real-model library, including SOI 101 when present, requires actual cases.')
    args.output.mkdir(parents=True, exist_ok=False)
    receipts, checks = [], []
    for point in points:
        identifier = point['id']
        devices = point['input']['devices']
        require(len(devices) == 1, f'{identifier}: only one-device point seeds are supported')
        device = devices[0]
        fact = libraries[device['library']]
        require(type(device['descriptorIndex']) is int and device['descriptorIndex'] == fact['descriptorIndex'],
                f'{identifier}: wrong case descriptor')
        library = Path(fact['path']).resolve(strict=True)
        require(digest(library) == fact['sha256'], f'{identifier}: artifact identity mismatch')
        require(all(value == 0 for value in device['previousState']),
                f'{identifier}: direct ABI observer requires zero accepted state')
        values = {unknown['id']: unknown['value'] for unknown in point['reference']['unknowns']}
        nodes = point['reference']['devices'][0]['rawNodes']
        command = [args.oracle, library, device['descriptorIndex'],
                   device['temperatureKelvin'], device['connectedTerminalCount'], 'e:all_parameters=1']
        for parameter in device['parameters']:
            scope = {'model': 'm', 'instance': 'i'}[parameter['scope']]
            value = parameter['value']
            kind = value['kind']
            tag = {'real': 'r', 'integer': 'i', 'string': 's'}[kind]
            command.append(f'p:{scope}:{tag}:{parameter["name"]}={value[kind]}')
        for node in nodes:
            value = values[node['unknownID']] if node.get('unknownID') else 0
            command.append(f'v:{node["name"]}={value!r}')
        size = library.stat().st_size
        for mode, mode_id, time, frequency in CONTEXTS:
            label = f'{identifier}-{mode}-{frequency or 0}'
            context = {'mode': mode, 'timeSeconds': time}
            if frequency is not None:
                context['noiseFrequencyHz'] = frequency
            oracle_command = command + [f'e:operating_point={int(context.get("operatingPoint", False))}',
                                        f'e:mode={mode_id}', f'e:time={time}',
                                        f'e:frequency={frequency or 0}']
            raw = run(oracle_command, args.output, label + '-oracle', receipts)
            reference = json.loads(raw)
            check_descriptor(fact, reference['descriptor'], reference['descriptorIndex'])
            check_flags(context, reference['evaluationFlags'], label)
            rejected_noise = [{'index': index, 'value': value,
                              'source': reference['noiseSources'][index]}
                             for index, value in enumerate(reference['noiseDensities'])
                             if not isinstance(value, (float, int)) or not math.isfinite(value)]
            request = {
                'schemaVersion': 3, 'operation': 'evaluate',
                'context': context, 'libraryPath': str(library), 'expectedSHA256': fact['sha256'],
                'expectedByteCount': size,
                'limits': {'maximumDescriptors': 64, 'maximumMetadataBytes': 16_777_216,
                           'maximumStorageBytes': 67_108_864},
                'readBudget': {'maximumPageByteCount': 65_536, 'maximumTotalByteCount': size,
                               'maximumPageCount': (size + 65_535)//65_536,
                               'maximumWorkUnitCount': 2*((size + 65_535)//65_536),
                               'maximumDurationNanoseconds': 10_000_000_000},
                'descriptorIndex': device['descriptorIndex'], 'parameters': device['parameters'],
                'simulationParameters': [{'name': 'gmin', 'value': {'kind': 'real', 'real': 0}}],
                'temperatureKelvin': device['temperatureKelvin'],
                'connectedTerminalCount': device['connectedTerminalCount'],
                'evaluationLimits': {'maximumWorkspaceBytes': 16_777_216, 'maximumDiagnosticCount': 128,
                                     'maximumDiagnosticBytes': 65_536, 'maximumStringBytes': 1_048_576},
                'localUnknowns': reference['localUnknowns'], 'previousState': device['previousState']}
            request_path = args.output/(label + '-request.json')
            report_path = args.output/(label + '-report.json')
            save(request_path, request)
            run([args.cli, 'evaluate', '--request', request_path, '--output', report_path, *storage],
                args.output, label + '-cli', receipts, expected=1 if rejected_noise else 0)
            # Verify the saved bytes through a fresh read, including the exact request binding.
            report = json.loads(report_path.read_bytes())
            require(same_json(report['input'], request), f'{label}: input round trip')
            require(report['requestBinding'] == {'sha256': digest(request_path),
                                                'byteCount': request_path.stat().st_size},
                    f'{label}: request binding')
            require(report['artifactBinding'] == {'sha256': fact['sha256'], 'byteCount': size},
                    f'{label}: artifact binding')
            if rejected_noise:
                failure = report.get('failure', {})
                require(not report['succeeded'] and not report.get('evaluation') and
                        failure.get('nativeStatus') == 19 and failure.get('field') == 'noise_density',
                        f'{label}: nonfinite raw-noise rejection contract must produce typed refusal, no evaluation')
                checks.append({'caseID': identifier, 'context': context, 'evaluationFlags': reference['evaluationFlags'], 'requestSHA256': digest(request_path),
                               'reportSHA256': digest(report_path), 'status': 'consumer-rejected-raw-noise',
                               'rejectedDirectABINoise': rejected_noise})
                continue
            require(report['succeeded'], f'{label}: failed report')
            check_descriptor(fact, report['descriptor']['name'], report['descriptor']['index'])
            topology = report['prepared']['topology']
            require([node['name'] for node in topology['nodes']] == reference['nodes'],
                    f'{label}: raw node order')
            require([node.get('activeUnknownIndex') for node in topology['nodes']] == reference['collapseMap'],
                    f'{label}: collapsed topology')
            require(topology['stateCount'] == reference['stateCount'] and
                    topology['activeUnknownCount'] == len(reference['localUnknowns']),
                    f'{label}: topology dimensions')
            resolved = report['prepared']['resolvedParameters']
            check_preparation(report['prepared'], reference, label)
            evaluation = report['evaluation']
            zero_canonicalizations = []
            values = {**evaluation, **jacobian(report)}
            for field in ['f', 'q', 'g', 'c', 'nextState']:
                zero_canonicalizations.extend(exact(values[field], reference[field], f'{label}.{field}'))
            exact(evaluation['noiseDensities'], [abs(value) for value in reference['noiseDensities']],
                  f'{label}.fixedBiasPSD')
            require(evaluation['outcomes'] == outcome_names(reference['modelFlags']) and
                    evaluation.get('maximumTimestep') == reference.get('maximumTimestep'),
                    f'{label}: outcomes or timestep bound')
            require(len(report['prepared']['noiseSources']) == len(evaluation['noiseDensities'])
                    if mode == 'noise' else not evaluation['noiseDensities'], f'{label}: noise dimensions')
            signed_noise = [{'index': index, 'rawSignedValue': value, 'source': reference['noiseSources'][index]}
                            for index, value in enumerate(reference['noiseDensities']) if value < 0]
            checks.append({'caseID': identifier, 'context': context, 'evaluationFlags': reference['evaluationFlags'], 'requestSHA256': digest(request_path),
                           'reportSHA256': digest(report_path), 'status': 'passed',
                           'resolvedParameterCount': len(resolved),
                           'noiseTransform': 'fixed-bias-small-signal-abs', 'signedDirectABINoise': signed_noise,
                           'jsonSignedZeroCanonicalizations': zero_canonicalizations})
    check_images(libraries)
    require(digest(args.manifest) == manifest_digest, 'Manifest changed')
    summary = {'schema': 'osdi.ordinary-cli-qualification.v1', 'status': 'passed',
               'manifestSHA256': manifest_digest, 'cliSHA256': digest(args.cli),
               'oracleSHA256': digest(args.oracle), 'caseCount': len(points),
               'persistenceScope': 'Point report JSON numbers retain finite nonzero binary64 bits; signed zero is numerically equal and encoder-canonicalized. API bits and precision explicit bit patterns are checked separately.',
               'requiredLibraryIDs': sorted(required_families),
               'excludedLibraryIDs': sorted({item['id'] for item in manifest['libraries']} - required_families),
               'toolSHA256': digest(__file__),
               'evaluatedContextCount': sum(check['status'] == 'passed' for check in checks),
               'signedNoiseContextCount': sum(bool(check.get('signedDirectABINoise')) for check in checks),
               'rejectedRawNoiseCount': sum(check['status'] == 'consumer-rejected-raw-noise' for check in checks),
               'checks': checks, 'commands': receipts,
               'qualificationScope': 'Exact artifact ABI/CLI consumer regression using fixed-bias small-signal PSD abs(raw signed OSDI noise) with typed nonfinite refusal; no physical qualification claim'}
    summary['modelNoiseQualificationStatus'] = ('incomplete-nonfinite-noise' if summary['rejectedRawNoiseCount']
                                                 else 'passed-at-sampled-contexts')
    save(args.output/'verification.json', summary)
    print(json.dumps({'consumerStatus': summary['status'], 'cases': len(points), 'contexts': len(checks),
                      'modelNoiseQualificationStatus': summary['modelNoiseQualificationStatus'],
                      'rejectedRawNoiseCount': summary['rejectedRawNoiseCount'],
                      'rejectedContexts': [{'caseID': check['caseID'], 'context': check['context'],
                                            'rejectedDirectABINoise': check['rejectedDirectABINoise']}
                                           for check in checks if check['status'] == 'consumer-rejected-raw-noise'],
                      'verification': str(args.output/'verification.json')}))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--oracle', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--image-directory', type=Path, help='Explicit private directory for verified BSIM images')
    parser.add_argument('--library-ids', nargs='+',
                        help='Explicit real-model library IDs; defaults to the retained baseline matrix plus advertised SOI 101')
    verify(parser.parse_args())
