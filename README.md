# swift-osdi

A Swift consumer of **OSDI 0.4** model libraries, with an ordinary native point
API and separate, explicitly qualified precision profiles. Verilog-A physics and
model compilation remain owned by the model source and external compiler.

```text
Trusted Verilog-A source -> external OpenVAF -> exact native model artifact
                                                   |
ArtifactAccessing + exact identity + caller budgets -> OSDIRuntime -> COSDI
                                                   |                 |
                                                   |          ordinary point values
                                                   |
                         qualified program + exact worker/profile
                                                   |
                                    optional precision child process
```

## Supported scope

The executable profile is **macOS 26 or later, Apple arm64, Swift 6.4.3 release**,
and thin Mach-O OSDI 0.4 libraries. Native model artifacts and process workers are
not WASM or Embedded artifacts. Portable contract values do not imply a portable
native runtime.

| Product | Responsibility |
|---|---|
| `OSDIContracts` | Immutable metadata, preparation, contexts, budgets and typed failures |
| `OSDIRuntime` | Exact artifact loading, limit functions, library lifetime, stable storage, point and optional precision sessions |
| `osdi` | `inspect`, `evaluate` and `precision` subcommands with structured JSON requests/reports |
| `osdi-precision-worker` | Optional GMP/MPFR arithmetic worker; requires separately qualified identity/profile |

| Profile | Result and caller obligation |
|---|---|
| Ordinary OSDI point | Every capability of OSDI 0.4: prepared topology/parameters, local F/Q/G/C, limiting corrections, operating-point values, outcomes, candidate next state, delays, source noise and timestep advice. [SPEC.md](SPEC.md) lists the requirements and their evidence |
| `stateless-precision-v1` | Qualified source-program F and Delta-Q enclosures at explicit high/low endpoints; G/C are approximate Newton aids |
| `stateless-smooth-box-v2` | Qualified smooth-box outward F/Q and spatial G/C bounds; unsupported nonsmooth faces fail explicitly |
| Guard/chart v3 | Source-bound conditional formula bounds and exact guard facts; no seam smoothness claim |
| Complete source decision cover v4 | Independently checked full source decision tree over the original box; no leaf nonemptiness or circuit root claim |
| Conditional constitutive identities v5 | Independently checked source-linear F/Q identities over the original box intersected with an explicit immutable coordinate quotient |

The caller supplies every active unknown, including internal variables, and every
previous state. The caller owns circuit assembly/solution, integration, accepted
history and rejected-step restoration. The precision profiles require stateless
source programs and exact semantic/numeric qualification inputs. Their finite
point/box results do not establish circuit trajectories, a complete operating
cover, time partials, all-history/all-phase/all-corner guarantees or foundry
qualification. SPEC.md limits the time that the SDK adds to one evaluation.

Load only **trusted ABI-conforming native binaries**. Loading runs native
constructors and foreign functions. Digest verification establishes exact bytes,
not publisher trust, a malicious-code sandbox or physical correctness. An
in-process model call cannot be forcibly interrupted; use an outer process
deadline for unbounded native code.

## Run tests

```sh
swift test
```

Ordinary tests automatically prepare their native fixtures in Swift and require
no Python or separate preparation command. SwiftPM reuses its incremental build;
external fixture builds reuse verified immutable artifacts under
`.build/osdi-fixture-cache-v1`. Unchanged reruns execute tests with no fixture
recompilation. Source/header, compiler/SDK, target or flag changes invalidate only
affected artifacts. Every invocation owns fresh mutable lifetime/diagnostic state.
The cache is local build data, not a substitute for running assertions.

The existing Swift 6.4 release/macOS SDK/Clang and numeric-library build
prerequisites still apply. Explicit real-model/independent precision qualification
tools retain Python where required; those gates are separate from ordinary tests.

## Version 3.0 migration

| 2.x behavior | 3.0 behavior |
|---|---|
| `$finish`, `$stop` and limited values fail the evaluation | They are `outcomes` of a successful result |
| Each evaluation calculates operating-point values that nobody can read | `includesOperatingPoint` requests them, and `operatingPointValue(at:)` reads one |
| Limiting is not available | `OSDINativeLibraryLoader(limitFunctions:)` and the context option `limiting` |
| Array parameters are refused | `OSDIParameterValue` has array cases |
| Models with `absdelay` are refused | Preparation succeeds with `suppliesDelayHistory: true` |
| Natures appear only as raw references | `OSDILibrary.natures`, `disciplines` and `nature(for:)` |
| `OSDINativeModelPreparer().prepare(library:descriptorIndex:options:)` | `library.makeModel(descriptorIndex:options:)` |
| `OSDINativeModelEvaluator().evaluate(model:context:…)` | `model.evaluate(context, …)`; pass `.dc` where no context was given |
| Matrices `g` and `c`, or `entryConductances` and `entryCapacitances` | `conductances` and `capacitances`, one value for each of `jacobianEntries` |
| `osdi evaluate` schemas 1 and 2 with `profile` | Schema 3 without `profile`; `context` is required for evaluate |
| Report field `modelFlags` of a successful evaluation | `outcomes` |
| `osdi inspect` schema 1 with `verifyStorage` | Schema 2 without it; the report has no `storageVerified` |
| `OSDIStorage` and `makeStorage` | Removed; a model owns its native storage |

A caller that assembles a circuit must read `outcomes`. A limited evaluation has not
converged, and its caller must subtract the limiting corrections from the residual.

## Version 2.0 migration

Version 2.0 exposes two Swift libraries, `OSDIContracts` and `OSDIRuntime`,
and two executables, `osdi` and `osdi-precision-worker`. COSDI is an internal C
target. Contracts use only the Swift standard library. The precision executable
owns its entrypoint and arithmetic components; ordinary products do not link GMP
or MPFR. Published 1.x tags and their original qualification evidence are unchanged.

| Previous 1.x command | Version 2.0 command |
|---|---|
| `osdi-inspect --request INPUT --output REPORT` | `osdi inspect --request INPUT --output REPORT` |
| `osdi-evaluate --request INPUT --output REPORT` | `osdi evaluate --request INPUT --output REPORT` |
| `osdi-evaluate --precision-request INPUT --output REPORT` | `osdi precision --request INPUT --output REPORT` |

JSON request/report schemas and Swift public library names remain unchanged.
Consumers of the former COSDI product must use the Swift Runtime API; its product
removal and executable changes require migrating 1.x consumers to version 2.0.
Existing 1.x tags remain unchanged.

## Build from a standalone checkout

Requires Swift 6.4.3 and an Xcode/macOS SDK supporting macOS 26.
Use the default `swift` executable.

The source-only release target is **3.0.1**. It supports every
capability of OSDI 0.4; see the [changelog](CHANGELOG.md). Release admission verifies the canonical
public `exact: "3.0.1"` consumer, API/CLI persistence and precision worker binding.

[Package.swift](Package.swift) requires exact public CircuiteFoundation **26.1021.1**;
[Package.resolved](Package.resolved) binds it to
`7b5ab9cfcd89eccd04e98fb8355bd8ed4d5596c3`. Host-only test support uses exact
SignoffToolSupport **26.1018.0**, bound to
`e15ea6cd60ca1957297aafbba839e51a478d735e`. Neither dependency requires a sibling
workspace, local override or mirror. See [RELEASING.md](RELEASING.md).

For cumulatively bounded snapshot construction, implement
`OSDIPrecisionSnapshotControlling` and call the public
`OSDIPrecisionSessionPreparing.snapshot(..., control:)` requirement. The caller
admits work and managed payload before use; the returned program and sessions
share receipts until their last owner is released. This profile requires ASCII
parameter, alias and simulation names and preserves exact UTF-8 string values.
`programByteCount` and `setupByteCount` inspect sizes without copying; extracting
`programBytes` or `setupBytes` creates caller-owned arrays requiring separate
admission. See the [contract](Sources/OSDIRuntime/SnapshotConstruction/DESIGN.md)
and [public consumer](Tools/OSDIConsumerVerification/PrecisionConsumerProbe.swift)
for the actual protocol, failure and lifetime paths. This managed-payload contract
does not bound allocator overhead or process RSS.

Python 3 is required by explicitly selected independent qualification tools; ordinary `swift test` uses Swift preparation and Apple Clang. Ordinary
runtime products do not link GMP or MPFR. Building all package products, or the
precision worker, additionally requires installed **GMP, MPFR and pkg-config**,
with their `.pc` files discoverable through `PKG_CONFIG_PATH` when necessary.
For a Homebrew environment, install those prerequisites explicitly:

```sh
brew install gmp mpfr pkgconf
pkg-config --modversion gmp mpfr
```

The independent precision worker builder requires `libgmp.a` and `libmpfr.a` as
well as headers; it records their identities and refuses missing archives. Other
installed prefixes can be selected with `--gmp-prefix`, `--mpfr-prefix` and
`--pkg-config`. Ordinary library/CLI users need no OpenVAF compiler at runtime.

Use a process-group deadline around ad hoc commands:

```sh
bounded() {
  python3 - "$@" <<'PYTIMEOUT'
import os
import signal
import subprocess
import sys
child = subprocess.Popen(sys.argv[2:], start_new_session=True)
try:
    code = child.wait(timeout=float(sys.argv[1]))
except BaseException:
    try:
        os.killpg(child.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    child.wait(timeout=5)
    raise
raise SystemExit(code)
PYTIMEOUT
}
bounded 600 swift build --product osdi --jobs 2
```

## Verification lanes

The current all-target SwiftPM test build also requires installed GMP/MPFR and
pkg-config, even when the precision qualification lane is not selected. The
[tracked runner](Tools/OSDIStandaloneVerification/DESIGN.md) starts from C
fixtures and the production API/CLI. Every child
process has a deadline, and each run uses a fresh output directory:

```sh
python3 Tools/OSDIStandaloneVerification/run.py \
  --output /absolute/path/to/new/ordinary-run --configuration debug --timeout-seconds 600
python3 Tools/OSDIStandaloneVerification/run.py \
  --output /absolute/path/to/new/precision-run --configuration release \
  --precision --timeout-seconds 600
```

| Lane | Evidence | External inputs |
|---|---|---|
| Ordinary | Admission, lifecycle, point API/CLI and precision transport contracts using tracked C fixtures | Swift, SDK, Clang, Python; GMP/MPFR/pkg-config for the test build |
| Optional deterministic precision | Actual numeric worker and tracked range/chart/cover/conditional-identity fixtures | Ordinary prerequisites plus GMP/MPFR static archives and pkg-config |
| Model qualification | Exact compiler/model/source/reference comparisons | Explicit retained model artifacts and qualification receipts |
| External consumer | A separate package using only public products; exact persisted API/CLI comparison | Public source/dependency versions and resolved commit bindings |

An ordinary/deterministic pass is not a real-model qualification pass. The runner
reports which lane ran; model-dependent Swift tests are explicitly disabled
unless model qualification is selected. Selecting model qualification requires
all of its declared inputs and missing evidence fails setup. CI does not download
proprietary models, use credentials or silently replace missing model evidence.

The [external consumer tool](Tools/OSDIConsumerVerification/DESIGN.md) performs a
fresh source/dependency resolution with explicit public version and commit
bindings; its
`--help` documents the exact invocation. It requires no experimental Swift flags
in the consuming package. Select `--precision` for the required 3.0.1 release/CI
public source-fact probe, including an actual optional precision export, borrowed
conditional identities, wrong-operation/limit refusals and explicit cleanup.
Ordinary mode remains available for lightweight point API/CLI checks. The source
and dependency licenses must permit that use.

## Public API

Depend on the public `OSDIContracts` and `OSDIRuntime` products. The point API has three
operations: `OSDINativeLibraryLoader.load`, `OSDILibrary.makeModel` and
`OSDIPreparedModel.evaluate`. The precision API has its own preparation and evaluation
protocols. Artifact access is injected through
CircuiteFoundation's `ArtifactAccessing`; runtime verifies the expected content
identity before loading staged bytes.

The separate [constitutive identity API](Sources/OSDIRuntime/ConstitutiveIdentities/DESIGN.md)
documents source-linear F/Q claims and their explicit coordinate conditions;
the [source checker contract](Sources/OSDIPrecisionWorker/ConstitutiveIdentities/DESIGN.md)
owns their proof scope and limitations.

```text
exact artifact reference + source + read budget + load limits
  -> OSDINativeLibraryLoader.load
  -> library.makeModel(descriptorIndex, options)
  -> immutable topology / resolved parameters + exclusive prepared model
  -> model.evaluate(context, unknowns, previousState)
  -> synchronous scoped output view
  -> close prepared model -> close library/source owners
```

Once a library has been loaded, a point consumer can prepare and evaluate with
caller-owned options and complete vectors:

```swift
import OSDIContracts
import OSDIRuntime

func residuals(
    library: borrowing OSDILibrary,
    options: OSDIPreparationOptions,
    context: OSDIEvaluationContext,
    unknowns: [Double],
    previousState: [Double]
) throws -> [Double] {
    var model = try library.makeModel(descriptorIndex: 0, options: options)
    defer { model.close() }
    return try model.evaluate(
        context, unknowns: unknowns.span, previousState: previousState.span
    ) { view in
        var values: [Double] = []
        values.reserveCapacity(view.f.count)
        for index in 0..<view.f.count { values.append(view.f[index]) }
        return values
    }
}
```

The output spans borrow prepared storage and cannot escape the callback. The
copy above is an explicit retained-output boundary. Noncopyable prepared models
and precision sessions own exclusive mutation; closing a library with live
leases fails. Fallible source/library/precision cleanup remains observable and
retryable through its retained cleanup owner. See the executable
[consumer source](Tools/OSDIConsumerVerification/ConsumerEntry.swift)
for complete artifact binding, API use and failure handling.

## JSON CLI

```sh
bounded 10 .build/debug/osdi inspect --request request.json --output report.json
bounded 10 .build/debug/osdi evaluate --request point-request.json --output point-report.json
bounded 10 .build/debug/osdi precision --request precision-request.json --output precision-report.json
```

Check both process exit status and report `succeeded`. Reports retain exact
request/artifact identities, stage-specific outputs and structured failure
facts. A preparation success means setup only. Evaluation reports are atomically
saved and strictly reloaded before success is reported.

All ordinary requests bind these required fields:

| Field | Contract |
|---|---|
| `libraryPath`, `expectedSHA256`, `expectedByteCount` | Trusted native image path and exact lowercase SHA-256/byte count |
| `limits` | Explicit `maximumDescriptors`, `maximumMetadataBytes`, `maximumStorageBytes` |
| `readBudget` | Explicit `maximumPageByteCount`, `maximumTotalByteCount`, `maximumPageCount`, `maximumWorkUnitCount`, `maximumDurationNanoseconds` |

Inspection uses schema `2` and refuses every other version. Its storage limit covers admitted
per-descriptor model/instance storage and advertised Jacobian capacities, not
aggregate process/image memory.

Ordinary evaluation uses schema `3` and refuses every other version. It adds:

| Field | Contract |
|---|---|
| `operation` | `prepare` or `evaluate` |
| `descriptorIndex` | Zero-based descriptor index |
| `parameters` | Name, model/instance scope and typed real/integer/string value or array |
| `simulationParameters` | Explicit name and typed real/string value |
| `temperatureKelvin`, `connectedTerminalCount` | Finite positive Kelvin and connected terminal count |
| `evaluationLimits` | Explicit workspace, diagnostic count/bytes and string byte limits |
| `localUnknowns`, `previousState` | Both required for evaluate; complete prepared-order vectors |
| `context` | Required for evaluate: `mode`, `timeSeconds`, and `noiseFrequencyHz` for noise; optional `limiting`, `operatingPoint` and `nodeset` |
| `limitFunctions`, `suppliesDelayHistory` | Optional: `spice3`, and the declaration for models with delays |

The modes are DC, AC, transient, transient initialization and fixed-bias source noise;
source noise is not output-circuit noise, Pnoise or stochastic transient noise. The report
states `outcomes` by name. `$finish`, `$stop` and limited values do not fail the evaluation.

Prepare first to discover raw-to-active/ground mappings, internal unknowns,
parameter values and state length. Generated setup owns defaults and given flags;
the CLI does not invent missing simulation parameters. Changes to parameters or
temperature can change the prepared topology.

F/Q have raw node length N, including collapsed raw nodes. The Jacobian has one conductance
and one capacitance for each entry of `OSDIPreparedModel.jacobianEntries`; every other
position is zero. Several prepared models can share one library
and can be evaluated at the same time. `nextState` is a candidate, with no implicit acceptance.
Workspace limits exclude mapped libraries, Swift/report serialization and total
RSS. Ordinary JSON canonicalizes signed zero; API comparisons preserve its bits.

### Keeping verified images across processes

By default a command removes its private image at close. To keep one protected
file per model SHA-256, append `--image-directory DIR` to `inspect`, `evaluate`
or `precision`. Use a dedicated, existing absolute directory owned by the caller
with mode 0700. Keep requests, original libraries and reports outside it. A
first evaluation creates the image directly. An earlier inspection is optional.
For precision, select the same directory as `stagingParentDirectory`. Only the
model is retained. The worker still has a private lifetime.

```sh
images="$PWD/model-images"
mkdir -m 700 "$images"
osdi evaluate --request point-request.json --output first.json --image-directory "$images"
osdi evaluate --request point-request.json --output second.json --image-directory "$images"
```

The SDK equivalent is `OSDINativeLibraryLoader(stagingParentDirectory: directory,
stagedCopyRetention: .kept)`. Every load reads the whole source and independently
checks the file and native ABI. A corrupt kept file fails the load. The caller
controls disk usage and removal after all users close. Never change the directory
or its contents during use. A kept file conveys no model state or qualification.

For four independent requests named by family, set `REQUESTS`, `OUTPUT` and
`IMAGES` to separate absolute directories. With `osdi` on PATH, a caller can
bound simultaneous new processes to four and wait for the whole group.

```sh
export REQUESTS OUTPUT IMAGES
printf '%s\0' bsim cmg img soi101 | xargs -0 -n 1 -P 4 sh -c '
  exec osdi evaluate --request "$REQUESTS/$1.json" --output "$OUTPUT/$1.json" \
    --image-directory "$IMAGES"
' worker
```

Check the group status and all four reports. Keep dependent steps in history
order. For multiple evaluations of a live model, retain its library and prepared
model in the SDK. See [measurements](Tools/OSDIPerformanceVerification/DESIGN.md#native-image-measurements).

## Optional precision and model qualification

Use `osdi precision --request INPUT --output REPORT`. Schema `1` profile
`stateless-precision-v1` selects `snapshot` or `evaluate`. Schema `2` profile
`stateless-smooth-box-v2` selects `enclose`, with lower/upper normalized high/low
vectors and same-mode endpoint contexts. Vector JSON carries both `values` and
matching binary64 `bitPatterns`; time contexts retain component bits.

Both profiles bind exact model, program/setup, worker, semantic profile and
numeric profile identities plus explicit precision, memory, work, startup,
evaluation, cleanup and report budgets. A profile digest is a caller-declared
qualification assumption; runtime artifact admission alone does not establish
its mathematical validity. Unsupported state/opcode/nonsmooth input, exhaustion,
cancellation and child failure are explicit failures with no partial success or
silent ordinary-point fallback.

Use the tracked request generation and verification tools:

```sh
bounded 30 python3 Tools/OSDIPrecisionVerification/build_worker.py --help
bounded 30 python3 Tools/OSDIPrecisionVerification/verify_cli.py --help
bounded 30 python3 Tools/OSDIPrecisionVerification/verify_range.py --help
bounded 30 python3 Tools/OSDIPrecisionVerification/verify_models.py --help
bounded 30 python3 Tools/OSDIPrecisionVerification/verify_soi101.py --help
bounded 30 python3 Tools/OSDIPrecisionVerification/independent_replay.py --help
```

The pinned upstream compiler/header authority is recorded in
[Source.json](ThirdParty/OpenVAF-Reloaded/Source.json). Ordinary numerical model
qualification requires a source-faithful full-residuals compiler profile and
exact model source/include/compiler/artifact receipts, beyond ABI compatibility.
Do not substitute an arbitrary ABI-compatible compiler output for that profile.
The source-only [compiler fixture](Tools/OpenVAFCompilerFixture/DESIGN.md)
retains an exact upstream patch, producer driver, semantic profile and provenance
for explicitly reproducing this qualification lane. It is not a product runtime
dependency. Its adapted profile has a new identity; historical compiler receipts
remain bound to their original profile and do not certify a new build.

| Retained model profile | Scope |
|---|---|
| BSIM-BULK 107.2.1 | Finite ordinary/precision model cases with exact retained inputs |
| BSIM-CMG 112.1.0 | Same bounded point/program scope |
| BSIM-IMG 103.1.0 | Same bounded point/program scope |
| BSIM-SOI 101.0.0 | Latest retained six-terminal `BODYMOD` profile; old SOI4.7 remains regression-only |

`verify_models.py --manifest` accepts explicit exact-bound programs/setup and
caller vectors/contexts. `verify_soi101.py` builds the package-owned independent
replay interpreter and runs its controls. `independent_replay.py` provides separate build, control
and compare commands with exact build provenance; no sibling checkout is
required. Model-dependent Swift suites require
the compiler, library, digest, current-family capture and precision inputs
listed in the [runner contract](Tools/OSDIStandaloneVerification/DESIGN.md) and
reported by setup diagnostics. `--legacy-soi-qualification` separately selects
the original four-family receipt regression and implies model qualification.
Retain those exact inputs and successful receipts; generated or failed checks are not qualification evidence. Historical
receipts only apply while their bound source/profile assumptions remain valid.

## License and source distribution

The SDK is licensed under **GPL-3.0-only**; see the root [LICENSE](LICENSE)
and [NOTICE](NOTICE).
The host-only test support also uses MIT-licensed SignoffToolSupport at exact
stable version `26.1018.0`; its original license is retained in the dependency checkout.
CircuiteFoundation is a separate **MIT-licensed** dependency at exact stable
version **26.1021.1**, bound by [Package.resolved](Package.resolved) to
[`7b5ab9cfcd89eccd04e98fb8355bd8ed4d5596c3`](https://github.com/1amageek/CircuiteFoundation/blob/7b5ab9cfcd89eccd04e98fb8355bd8ed4d5596c3/LICENSE).
Preserve its copyright and license notice when redistributing its source. Upstream OSDI header license text,
notices and exact provenance remain under
[ThirdParty/OpenVAF-Reloaded](ThirdParty/OpenVAF-Reloaded).

The retained support materials and documentation in
[Tools/OpenVAFCompilerFixture](Tools/OpenVAFCompilerFixture/DESIGN.md) are an
exception to the root SDK license: they retain **OpenVAFSupport Attribution
License 1.0** under their [NOTICE](Tools/OpenVAFCompilerFixture/NOTICE).
OpenVAFSupport — Copyright (c) 2026, 1amageek — originates from
[swift-openvaf](https://github.com/1amageek/swift-openvaf). Preserve the complete
notice and its visible attribution requirements. Upstream-derived compiler patch
material remains subject to its upstream GPL terms as that notice specifies.

Version 3.0.1 is prepared as a **source-only** distribution. No compiled CLI, precision worker,
model library or GMP/MPFR archive is included as a release asset. Local builds
remain supported; binary redistribution requires reviewing the actual linked
licenses and satisfying their corresponding-source/relinking obligations.

See [RELEASING.md](RELEASING.md) for the release gate,
[CHANGELOG.md](CHANGELOG.md) for version changes, and [DESIGN.md](DESIGN.md) for
contract ownership. Release metadata does not by itself establish publication or
numerical qualification.
