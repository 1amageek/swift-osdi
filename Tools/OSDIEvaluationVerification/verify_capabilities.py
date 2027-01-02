#!/usr/bin/env python3
"""Verify point CLI reports of compiled models against the independent direct ABI."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from itertools import product
import json
import os
import shutil

from build import digest, run, save
from family_identity import check_descriptor, check_images, require, select
from verify_families import check_flags, check_preparation, exact, jacobian, outcome_names, same_json

MODES = {'dc': 0, 'ac': 1, 'transient': 2, 'transientInitialization': 3, 'noise': 4}
LIMITING = {'disabled': 0, 'initializing': 1, 'enabled': 2}
# The values of natures.va. The direct ABI reads the same table as the SDK, so it cannot show that
# the compiler wrote a wrong range.
NATURE_ATTRIBUTES = {
    'Potential': [{'name': 'abstol', 'value': {'kind': 'real', 'real': 1e-6}},
                  {'name': 'access', 'value': {'kind': 'string', 'string': 'V'}},
                  {'name': 'units', 'value': {'kind': 'string', 'string': 'V'}}],
    'Flow': [{'name': 'abstol', 'value': {'kind': 'real', 'real': 1e-12}},
             {'name': 'access', 'value': {'kind': 'string', 'string': 'I'}},
             {'name': 'units', 'value': {'kind': 'string', 'string': 'A'}}]}


def parameter_arguments(parameters):
    tags = {'real': 'r', 'integer': 'i', 'string': 's'}
    scopes = {'model': 'm', 'instance': 'i'}
    return [f'p:{scopes[p["scope"]]}:{tags[p["value"]["kind"]]}:{p["name"]}={p["value"][p["value"]["kind"]]}'
            for p in parameters]


def check(point, args, receipts):
    """Compare one point and return its record."""
    label, library, context = point['label'], point['library'], dict(point['context'])
    context['operatingPoint'] = True
    frequency = context.get('noiseFrequencyHz', 0)
    command = [args.oracle, library, point['descriptor'], point['temperature'], point['terminals'],
               *parameter_arguments(point['parameters']),
               *[f'v:{name}={value!r}' for name, value in point['potentials'].items()],
               *[f's:{index}={value!r}' for index, value in enumerate(point.get('states', []))],
               'e:complete=1', f'e:operating_point={int(context["operatingPoint"])}', 'e:all_parameters=1', f'e:mode={MODES[context["mode"]]}', f'e:time={context["timeSeconds"]!r}',
               f'e:frequency={frequency!r}', f'e:limiting={LIMITING[context.get("limiting", "disabled")]}',
               f'e:nodeset={int(context.get("nodeset", False))}']
    reference = json.loads(run(command, args.output, label + '-oracle', receipts))
    check_flags(context, reference['evaluationFlags'], label)
    size = library.stat().st_size
    pages = (size + 65_535) // 65_536
    request = {
        'schemaVersion': 3, 'operation': 'evaluate', 'context': context,
        'limitFunctions': 'spice3', 'suppliesDelayHistory': True,
        'libraryPath': str(library), 'expectedSHA256': digest(library), 'expectedByteCount': size,
        'limits': {'maximumDescriptors': 64, 'maximumMetadataBytes': 16_777_216, 'maximumStorageBytes': 67_108_864},
        'readBudget': {'maximumPageByteCount': min(65_536, size), 'maximumTotalByteCount': size, 'maximumPageCount': pages,
                       'maximumWorkUnitCount': 2 * pages, 'maximumDurationNanoseconds': 10_000_000_000},
        'descriptorIndex': point['descriptor'], 'parameters': point['parameters'],
        'simulationParameters': [{'name': 'gmin', 'value': {'kind': 'real', 'real': 0}}],
        'temperatureKelvin': point['temperature'], 'connectedTerminalCount': point['terminals'],
        'evaluationLimits': {'maximumWorkspaceBytes': 16_777_216, 'maximumDiagnosticCount': 128,
                             'maximumDiagnosticBytes': 65_536, 'maximumStringBytes': 1_048_576},
        'localUnknowns': reference['localUnknowns'],
        'previousState': point.get('states', [0] * reference['stateCount'])}
    request_path, report_path = args.output / f'{label}-request.json', args.output / f'{label}-report.json'
    save(request_path, request)
    storage = ['--image-directory', args.image_directory] if 'family' in point and args.image_directory else []
    message = run([args.cli, 'evaluate', '--request', request_path, '--output', report_path, *storage],
                  args.output, label + '-cli', receipts)
    report = json.loads(report_path.read_bytes())
    require(report['succeeded'] and same_json(report['input'], request), f'{label}: failed or wrong request')
    require(report['requestBinding'] == dict(sha256=digest(request_path), byteCount=request_path.stat().st_size),
            f'{label}: request binding')
    if 'family' in point:
        fact = point['family']
        check_descriptor(fact, reference['descriptor'], reference['descriptorIndex'])
        check_descriptor(fact, report['descriptor']['name'], report['descriptor']['index'])
        require(report['artifactBinding']['sha256'] == fact['sha256'], f'{label}: image mismatch')
    prepared, evaluation = report['prepared'], report['evaluation']
    check_preparation(prepared, reference, label)
    values = {**evaluation, **jacobian(report)}
    for field in ['f', 'q', 'g', 'c', 'nextState']:
        exact(values[field], reference[field], f'{label}.{field}')
    exact(evaluation['noiseDensities'], [abs(value) for value in reference['noiseDensities']], f'{label}.noise')
    exact(evaluation['resistiveLimitingCorrections'], reference['limitF'], f'{label}.limitF')
    exact(evaluation['reactiveLimitingCorrections'], reference['limitQ'], f'{label}.limitQ')
    require(evaluation['outcomes'] == outcome_names(reference['modelFlags']), f'{label}: outcomes {evaluation["outcomes"]}')
    stated = message.strip().partition('; outcomes: ')[2]
    require(stated == ', '.join(evaluation['outcomes']), f'{label}: message {message!r}')
    require(evaluation['operatingPoint'] == reference['operatingPoint'], f'{label}: operating point')
    require(evaluation['noiseParameters'] == reference['noiseParameters'], f'{label}: noise parameters')
    require([dict(d) for d in evaluation['delays']] ==
            [{k: v for k, v in d.items() if k.endswith('Seconds')} for d in reference['delays']], f'{label}: delays')
    require([[d['input']['positiveNodeIndex'], d['input'].get('negativeNodeIndex', 2**32 - 1), d['outputNodeIndex']]
             for d in prepared['delays']] ==
            [[d['positive'], d['negative'], d['output']] for d in reference['delays']], f'{label}: delay nodes')
    require([[i['positiveNodeIndex'], i.get('negativeNodeIndex', 2**32 - 1)] for i in prepared['inputs']]
            == reference['inputs'], f'{label}: inputs')
    for table in ['natures', 'disciplines']:
        require(prepared['library'][table] == reference[table], f'{label}: {table}')
    for nature in prepared['library']['natures']:
        names = [attribute['name'] for attribute in nature['attributes']]
        require(len(names) == len(set(names)), f'{label}: {nature["name"]} has an attribute of another entry')
    return {'label': label, 'librarySHA256': digest(library), 'context': context, 'evaluationFlags': reference['evaluationFlags'], 'status': 'passed',
            'outcomes': evaluation['outcomes'], 'operatingPointCount': len(evaluation['operatingPoint']),
            'noiseParameterCount': len(evaluation['noiseParameters']), 'natureCount': len(prepared['library']['natures']),
            'requestSHA256': digest(request_path), 'reportSHA256': digest(report_path)}


def capability_points(library):
    """Return the points of capabilities.va. Each one has a property that the caller checks."""
    def point(name, descriptor, voltage, mode='dc', time=0, **options):
        states = options.pop('states', [])
        return {'label': name, 'library': library, 'descriptor': descriptor, 'temperature': 300, 'terminals': 2,
                'parameters': [], 'potentials': {'a': voltage, 'c': 0}, 'states': states,
                'context': {'mode': mode, 'timeSeconds': time, **options}}
    return [
        point('limit-disabled', 0, 0.9, states=[0.65]), point('limit-initializing', 0, 0.9, limiting='initializing', states=[0.65]),
        point('limit-enabled', 0, 0.9, limiting='enabled', states=[0.65]),
        point('limit-enabled-reverse', 0, 0.9, limiting='enabled', states=[-1]),
        point('limit-enabled-small-step', 0, 0.62, limiting='enabled', states=[0.61]),
        point('limit-enabled-transient', 0, 0.9, 'transient', 1e-9, limiting='enabled', states=[0.65]),
        point('delay', 1, 0.5, 'transient', 1e-9), point('finish', 2, 2), point('stop', 2, -2), point('no-request', 2, 0.5),
        point('nodeset-dc', 3, 1, nodeset=True), point('nodeset-initialization', 3, 1, 'transientInitialization', nodeset=True),
        point('no-nodeset', 3, 1), point('noise', 4, 1, 'noise', noiseFrequencyHz=5.0)]


def nature_point(library):
    return {'label': 'natures', 'library': library, 'descriptor': 0, 'temperature': 300, 'terminals': 2,
            'parameters': [], 'potentials': {'a': 1, 'c': 0}, 'context': {'mode': 'dc', 'timeSeconds': 0}}


def family_points(manifest, libraries):
    points = []
    for case in manifest['cases']:
        device = case['input']['devices'][0]
        if device['library'] not in libraries:
            continue
        fact = libraries[device['library']]
        require(type(device['descriptorIndex']) is int and device['descriptorIndex'] == fact['descriptorIndex'],
                f'{case["id"]}: wrong case descriptor')
        library = Path(fact['path']).resolve(strict=True)
        require(digest(library) == fact['sha256'], f'{case["id"]}: artifact identity mismatch')
        values = {unknown['id']: unknown['value'] for unknown in case['reference']['unknowns']}
        potentials = {node['name']: values[node['unknownID']] if node.get('unknownID') else 0
                      for node in case['reference']['devices'][0]['rawNodes']}
        for mode, time, frequency in [('dc', 0, None), ('transient', 1e-8, None), ('noise', 0, 100.0)]:
            context = {'mode': mode, 'timeSeconds': time}
            if frequency:
                context['noiseFrequencyHz'] = frequency
            points.append({'label': f'{case["id"]}-{mode}', 'library': library, 'family': fact, 'descriptor': device['descriptorIndex'],
                           'temperature': device['temperatureKelvin'], 'terminals': device['connectedTerminalCount'],
                           'parameters': device['parameters'], 'potentials': potentials, 'context': context})
    require({p['library'] for p in points} == {Path(libraries[i]['path']).resolve() for i in libraries},
            'Every selected family needs a case')
    return points


def check_report_edges(args, fixtures, receipts):
    """Exercise the real report writer, rereader and terminal messages with an ABI fixture."""
    library = args.output / 'report-edges.dylib'
    run(['/usr/bin/clang', '-dynamiclib', '-DCAPABILITY_MODE=2', '-I', fixtures.parents[2] / 'Sources/COSDI/ABI',
         fixtures / 'capability.c', '-o', library], args.output, 'compile-report-edges', receipts)
    size = library.stat().st_size
    pages = (size + 65535) // 65536
    request = json.loads((args.output / 'nodeset-dc-request.json').read_bytes())
    request.update(libraryPath=str(library), expectedSHA256=digest(library), expectedByteCount=size,
                   descriptorIndex=0, parameters=[], simulationParameters=[], connectedTerminalCount=2,
                   previousState=[0], context=dict(mode='dc', timeSeconds=0, operatingPoint=True))
    request['readBudget'].update(maximumTotalByteCount=size, maximumPageByteCount=min(size, 65536),
                                 maximumPageCount=pages, maximumWorkUnitCount=2 * pages)
    setup = json.loads(run([args.oracle, library, 0, request['temperatureKelvin'], 2,
                            'e:all_parameters=1', 'e:setup_only=1'], args.output, 'array-setup', receipts))
    for voltage, selector, expected in [(2, 0, 1.5), (2, 71, 'nan'), (2, 72, 'infinity'), (-11, 73, '-infinity')]:
        label = f'report-{selector}'
        request['localUnknowns'] = [voltage, 0.5, selector]
        src, dst = args.output / f'{label}.json', args.output / f'{label}-result.json'
        save(src, request)
        message = run([args.cli, 'evaluate', '--request', src, '--output', dst], args.output, label, receipts)
        report = json.loads(dst.read_bytes())
        require(report['succeeded'] and report['prepared']['setupOutcomes'] == ['finishRequested'], label)
        check_preparation(report['prepared'], setup, label)
        evaluation = report['evaluation']
        vector = next(x['value'] for x in evaluation['operatingPoint'] if x['name'] == 'vector')
        require(vector == dict(kind='realArray', reals=[voltage - 0.5, expected]), label)
        require('setup outcomes: finishRequested' in message, label)
        require(evaluation['outcomes'] == (['stopRequested'] if voltage < 0 else []), label)
        require(('; outcomes: stopRequested' in message) == (voltage < 0), label)
    check_flag_transport(args, fixtures, receipts, request)
    request['parameters'] = [dict(name='widths', scope='instance', value=vector)]
    save(src := args.output / 'nonfinite-input.json', request)
    dst = args.output / 'nonfinite-input-result.json'
    run([args.cli, 'evaluate', '--request', src, '--output', dst], args.output, 'nonfinite-input', receipts, expected=1)
    rejection = json.loads(dst.read_bytes())
    require(not rejection['succeeded'] and 'evaluation' not in rejection, 'Exceptional input reached evaluation')


def check_flag_transport(args, fixtures, receipts, request):
    # A separate model returns the exact flags it received in its first residual.
    flags_library = args.output / 'flags.dylib'
    run(['/usr/bin/clang', '-dynamiclib', '-DCAPABILITY_MODE=4', '-I', fixtures.parents[2] / 'Sources/COSDI/ABI',
         fixtures / 'capability.c', '-o', flags_library], args.output, 'compile-flags', receipts)
    size = flags_library.stat().st_size
    pages = (size + 65535) // 65536
    request = dict(request, readBudget=dict(request['readBudget']))
    request.update(libraryPath=str(flags_library), expectedSHA256=digest(flags_library),
                   expectedByteCount=size, localUnknowns=[2, 0.5, 0])
    request['readBudget'].update(maximumTotalByteCount=size, maximumPageByteCount=min(size, 65536),
                                 maximumPageCount=pages, maximumWorkUnitCount=2*pages)
    for mode in MODES:
        nodesets = [False, True] if mode in ('dc', 'transientInitialization') else [False]
        for op, limiting, nodeset in product([False, True], LIMITING, nodesets):
            label = f'flags-{mode}-{int(op)}-{limiting}-{int(nodeset)}'
            context = dict(mode=mode, timeSeconds=0, operatingPoint=op, limiting=limiting, nodeset=nodeset)
            if mode == 'noise':
                context['noiseFrequencyHz'] = 100
            request['context'] = context
            src, dst = args.output / f'{label}.json', args.output / f'{label}-result.json'
            save(src, request)
            run([args.cli, 'evaluate', '--request', src, '--output', dst], args.output, label, receipts)
            observed = json.loads(dst.read_bytes())['evaluation']['f'][0]
            check_flags(context, observed, label)


def verify(args):
    args.output.mkdir(parents=True, exist_ok=False)
    here = Path(__file__).resolve().parent
    fixtures = here.parents[1] / 'Tests/OSDIEvaluationTests/Fixtures'
    receipts, compiled = [], {}
    for name in ['capabilities', 'natures']:
        snapshot, compiled[name] = args.output / f'{name}.va', args.output / f'{name}.osdi'
        shutil.copyfile(fixtures / snapshot.name, snapshot)
        run([args.compiler, '--full-residuals', '-O', '1', '--target', 'aarch64-apple-darwin', snapshot,
             '-o', compiled[name]], args.output, f'compile-{name}', receipts)
    library = compiled['capabilities']
    manifest_digest = digest(args.manifest)
    manifest = json.loads(args.manifest.read_bytes())
    libraries = select(manifest['libraries'], args.library_ids)
    points = [*capability_points(library), nature_point(compiled['natures']), *family_points(manifest, libraries)]
    with ThreadPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as pool:
        checks = list(pool.map(lambda point: check(point, args, receipts), points))
    # The comparison alone would pass if neither side exercised a capability.
    outcomes = {item['label']: item['outcomes'] for item in checks}
    for label, expected in [('limit-disabled', []), ('limit-initializing', ['limited']), ('limit-enabled', ['limited']),
                            ('limit-enabled-small-step', []), ('finish', ['finishRequested']),
                            ('stop', ['stopRequested']), ('no-request', [])]:
        require(outcomes[label] == expected, f'{label}: {outcomes[label]}')
    reports = {name: json.loads((args.output / f'{name}-report.json').read_bytes())
               for name in ['nodeset-dc', 'no-nodeset', 'delay', 'noise', 'natures']}
    observed = {nature['name']: nature['attributes'] for nature in reports['natures']['prepared']['library']['natures']}
    require(observed == NATURE_ATTRIBUTES, f'natures: {observed}')
    require(reports['nodeset-dc']['evaluation']['f'][0] == 2 * reports['no-nodeset']['evaluation']['f'][0], 'nodeset')
    require(len(reports['delay']['evaluation']['delays']) == 1, 'delay')
    require([source['kind'] for source in reports['noise']['prepared']['noiseSources']].count(2) == 1
            and len(reports['noise']['evaluation']['noiseParameters']) == 2, 'noise source types')
    require(all(item['operatingPointCount'] > 0 for item in checks[len(capability_points(library)) + 1:]),
            'Every family declares operating-point values')
    check_report_edges(args, fixtures, receipts)
    check_images(libraries)
    require(digest(args.manifest) == manifest_digest, 'Manifest changed')
    summary = {'schema': 'osdi.capability-qualification.v1', 'status': 'passed', 'sourceSHA256': {name: digest(fixtures / f'{name}.va') for name in compiled},
               'compilerSHA256': digest(args.compiler), 'cliSHA256': digest(args.cli), 'oracleSHA256': digest(args.oracle),
               'manifestSHA256': manifest_digest, 'toolSHA256': digest(__file__),
               'requiredLibraryIDs': sorted(args.library_ids), 'checks': checks, 'commands': receipts}
    save(args.output / 'verification.json', summary)
    print(json.dumps({'status': 'passed', 'points': len(checks), 'verification': str(args.output / 'verification.json')}))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ['--manifest', '--cli', '--oracle', '--compiler', '--output']:
        parser.add_argument(name, type=lambda value: Path(value).resolve(), required=True)
    parser.add_argument('--image-directory', type=Path, help='Explicit private directory for verified BSIM images')
    parser.add_argument('--library-ids', nargs='+', required=True, help='The model families of the manifest to verify')
    verify(parser.parse_args())
