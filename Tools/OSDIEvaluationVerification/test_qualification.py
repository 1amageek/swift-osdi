"""Counterexamples for BSIM measurement and independent observation."""
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, main
from unittest.mock import patch
from types import SimpleNamespace
import json
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'OSDIPerformanceVerification'))
from build import digest, save
import compare_preparation
import verify_performance


class MeasurementTests(TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.facts = []
        for family, name in [('bsim', 'bsimbulk'), ('cmg', 'bsimcmg_va'), ('img', 'bsimimg'), ('soi101', 'bsimsoi')]:
            path = self.root / family
            path.write_text(name)
            self.facts.append(dict(id=family, path=str(path), sha256=digest(path), descriptorIndex=0, descriptorName=name))

    def expect_refusal(self, facts):
        manifest = self.root / 'manifest.json'
        save(manifest, dict(libraries=facts))
        for module, check in [(compare_preparation, compare_preparation.compare),
                              (verify_performance, verify_performance.verify)]:
            with self.subTest(tool=module.__name__), patch.object(module, 'run', side_effect=AssertionError('ran probe')):
                args = SimpleNamespace(manifest=manifest, output=self.root / module.__name__,
                                       baseline=manifest, candidate=manifest, probe=manifest,
                                       library_ids=[item['id'] for item in self.facts], pairs=4, runs=5)
                with self.assertRaises(RuntimeError):
                    check(args)

    def test_alias(self):
        self.expect_refusal([dict(item, path=self.facts[0]['path'], sha256=self.facts[0]['sha256'])
                             for item in self.facts])

    def test_duplicate(self):
        self.expect_refusal(self.facts + [self.facts[0]])

    def test_wrong_family(self):
        self.facts[1]['descriptorName'] = 'bsimbulk'
        self.expect_refusal(self.facts)

    def test_nonzero_index(self):
        self.facts[1]['descriptorIndex'] = 1
        self.expect_refusal(self.facts)

    def test_every_sample(self):
        from family_identity import check_observation
        fact = self.facts[2]
        sample = dict(descriptor='bsimimg', descriptorIndex=0, imageSHA256=fact['sha256'])
        check_observation(fact, sample)
        for field, value in [('descriptor', 'bsimbulk'), ('descriptorIndex', 1), ('descriptorIndex', False),
                             ('imageSHA256', self.facts[0]['sha256'])]:
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                check_observation(fact, {**sample, field: value})

    def test_tools_refuse_a_late_substitution(self):
        manifest = self.root / 'manifest.json'
        save(manifest, dict(libraries=self.facts))
        samples = [dict(descriptor=f['descriptorName'], descriptorIndex=0, imageSHA256=f['sha256'],
                        library=f['path'], repeatedPreparationNS=[1] * 31, preparationAllocations=1)
                   for f in self.facts]
        changed = dict(samples[-1], imageSHA256=samples[0]['imageSHA256'])
        for module, check, series in [
            (compare_preparation, compare_preparation.compare,
             [row for row in samples for _ in range(2)][:-1] + [changed]),
            (verify_performance, verify_performance.verify, [samples, samples[:-1] + [changed]])
        ]:
            args = SimpleNamespace(manifest=manifest, output=self.root / module.__name__,
                                   baseline=manifest, candidate=manifest, probe=manifest,
                                   library_ids=[item['id'] for item in self.facts], pairs=4, runs=5)
            with self.subTest(tool=module.__name__), patch.object(module, 'run', side_effect=map(json.dumps, series)):
                with self.assertRaisesRegex(RuntimeError, 'soi101: wrong measured image'):
                    check(args)


class ObservationTests(TestCase):
    def test_snapshot(self):
        from verify_families import check_preparation
        meta = dict(index=0, kind='instance', type='real', arrayLength=2, names=['width', 'w'],
                    description='Widths', units='m')
        value = dict(kind='realArray', reals=[1, 2])
        row = dict(parameter=meta, value=value, isGiven=False)
        prepared = dict(parameterMetadata=[meta], resolvedParameters=[dict(row, scope='model'),
                        dict(row, scope='instance')], setupOutcomes=[], diagnostics=[dict(level=1, message='note')])
        native = dict(parameters=[dict(meta, kind=1, type=0, modelValue=value, modelGiven=False,
                                       instanceValue=value, instanceGiven=False)],
                      setupFlags=0, setupDiagnostics=[dict(level=1, message='note')])
        check_preparation(prepared, native, 'valid')
        error_log = [dict(level=4, message='setup failed')]
        with self.assertRaisesRegex(RuntimeError, 'logged an error'):
            check_preparation(dict(prepared, diagnostics=error_log),
                              dict(native, setupDiagnostics=error_log), 'error')
        for field, change in [('parameterMetadata', []), ('resolvedParameters', [row]), ('setupOutcomes', ['stopRequested']),
                              ('diagnostics', []), ('diagnostics', [dict(level=1, message='extra')])]:
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                check_preparation({**prepared, field: change}, native, field)
        for key, replacement in [('parameter', dict(meta, type='integer')), ('parameter', dict(meta, kind='model')),
                                 ('parameter', dict(meta, arrayLength=1)), ('value', dict(value, reals=[2, 1])),
                                 ('value', dict(value, reals=[True, 2])), ('isGiven', 0)]:
            bad = deepcopy(prepared)
            bad['resolvedParameters'][-1][key] = replacement
            with self.subTest(field=key), self.assertRaises(RuntimeError):
                check_preparation(bad, native, key)

    def test_complete_word(self):
        from verify_families import check_flags
        for context, expected in [(dict(mode='dc'), 34831), (dict(mode='dc', operatingPoint=True), 34863),
                                  (dict(mode='noise'), 5151), (dict(mode='transientInitialization'), 57359)]:
            check_flags(context, expected, 'valid')
            for mask in [32, 1, 65536, 1 << 31]:
                with self.assertRaises(RuntimeError):
                    check_flags(context, expected ^ mask, 'changed')


if __name__ == '__main__':
    main()
