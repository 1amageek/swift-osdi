# swift-osdi 3.0 Specification

## Purpose

swift-osdi lets a Swift simulator use every capability that a compiled OSDI 0.4 model
declares. The SDK owns the ABI: loading, setup, evaluation, storage and lifetime.
The caller owns the circuit: equations, solving, integration, accepted history and the
choice of every option. Device physics stays in the model.

This file owns requirements and acceptance. [DESIGN.md](DESIGN.md) and its children own
the implementation contracts. Compatibility with 2.x declarations is not required.

## Terms

| Term | Meaning |
|---|---|
| Supported | A public API exposes the item, and a test exercises its success and its failure |
| Derived | The SDK does not call the item. Public values give the same result, as stated in the reason |
| Internal | The SDK uses the item, and it has no meaning for a caller |

There is no "unsupported" class. An item that a model can require and the SDK cannot
serve blocks the release.

## Requirements

### Interface

- **IFC-1** A loaded library makes a model, and the model evaluates itself. There is one
  evaluation function, and the caller always gives the analysis context. An error of the
  function that reads the result reaches the caller unchanged.
- **IFC-2** The Jacobian has one form: a conductance and a capacitance for each prepared
  entry. Every position without an entry is zero.
- **IFC-3** The `osdi evaluate` command has one request format, schema 3. Another version
  fails with a typed reason before the library is opened. Each fact of a report has one
  place and one name.

### Coverage

- **COV-1** Every macro, structure field and exported symbol of the pinned `osdi_0_4.h`
  has exactly one class in [the coverage table](Sources/COSDI/ABI/Coverage.json). The table
  also holds the symbols of the compiler extension that the precision profiles read.
- **COV-2** Each Supported entry names a requirement of this file. Each Derived or
  Internal entry gives a reason.

### Operating-point values

- **OPV-1** The caller can read each operating-point value (`gm`, `vth` and similar) of
  the latest evaluation, with its name, aliases, unit, type and description.
- **OPV-2** The caller requests the calculation. Without the request, a read fails with a
  typed error and never returns an old value.
- **OPV-3** The SDK reads a value only when the caller asks for it. A nonfinite value
  stays visible as that value's fact and does not fail the evaluation, because it takes no
  part in the circuit equations.

### Limiting

- **LIM-1** The caller chooses one state for each evaluation: disabled, initializing or
  enabled. Disabled is the default.
- **LIM-2** The caller chooses the limit functions when it loads the library. The SDK
  offers the SPICE3F5 functions `pnjlim`, `fetlim` and `limvds` as an explicit choice and
  never installs them silently. The caller can supply any other function.
- **LIM-3** Loading with limit functions fails if the model declares a name and argument
  count that the chosen functions do not have. The error names the function.
- **LIM-4** A request for limiting fails if the model has a limit table and the library was
  loaded without limit functions.
- **LIM-5** The result gives the resistive and reactive limiting corrections
  `J (v_limited - v)` for each node. The caller subtracts them from the residual at `v`.
- **LIM-6** One native image has one limit table. Loads that share the image (kept copies)
  must choose the same functions. A different choice fails and changes nothing.
- **LIM-7** Limited values are an outcome, not a failure. A model can report them also
  while limiting is disabled, because `$discontinuity(-1)` sets the same flag.

### Array parameters

- **ARR-1** Real, integer and string arrays can be assigned and read back completely.
- **ARR-2** An assignment with a different length or element type fails. The SDK never
  truncates, pads or converts.

### Delay

- **DLY-1** The prepared topology lists each delay: input nodes, output node, and whether a
  maximum delay exists. The Jacobian of the model has no position for the row of an output
  node, so the topology names the row that the caller must add.
- **DLY-2** Each result gives the current delay and the maximum delay in seconds.
- **DLY-3** A negative or nonfinite delay fails the evaluation. The caller owns the delayed
  waveform and the equation of the output node. The prepared model states this obligation. Preparation succeeds only if the caller declares
  that it provides delay history.

### Simulation control

- **CTL-1** `$finish` and `$stop` are outcomes of a successful evaluation. The result keeps
  its values and states each request. Requests during setup are outcomes of the preparation.
- **CTL-2** `$fatal`, a logged error and an unknown flag remain typed failures without a
  result.
- **CTL-3** The caller can add the nodeset condition to a DC or transient-initialization
  evaluation. Other modes refuse it.

### Physical descriptions

- **NAT-1** The caller can read each nature and discipline: name, parent, derivative and
  integral nature, domain and attributes, including `abstol`.
- **NAT-2** Every nature reference of a node resolves to such a description or states that
  none exists.
- **NAT-3** Model inputs and constant Jacobian entries are public structural facts.

### Noise

- **NOI-1** Sources state their type: white, flicker or table.
- **NOI-2** The caller can read the density at a frequency, and the power and exponent of
  each white or flicker source. A table source has no such pair and states that.
- **NOI-3** A nonfinite noise value fails the evaluation.

### Retained guarantees

- **RET-1** Exact artifact identity, bounded resources, typed failures, retryable cleanup,
  exclusive mutation of a prepared model, and concurrent evaluation of different models of
  one library stay as DESIGN.md defines them.
- **RET-2** No failure becomes a default value, and no request is silently reduced.
- **RET-3** The precision profiles v1 to v5 keep their contracts.

### Accuracy

- **ACC-1** For BSIM-BULK, BSIM-CMG, BSIM-IMG and BSIM-SOI, F, Q, G, C, next state, noise
  and operating-point values equal an independent direct call of the ABI bit for bit.
  Signed zeros count as equal. Noise densities compare as magnitudes.
- **ACC-2** Every request option (limiting, operating point) leaves the
  values that it does not concern bit-identical.

### Performance

The model owns the time of its callbacks. The SDK owns the time that it adds to them.

- **PRF-1** For each of the four families, the SDK adds at most 100 ns to one evaluation:
  the median SDK time minus the median time of the same direct ABI
  callbacks, measured alternately in one process. The direct side also copies the unknowns
  and clears the Jacobian buffers, because every caller of the ABI must do this.
- **PRF-2** Repeated evaluation allocates no heap memory.
- **PRF-3** Not requesting an option costs nothing measurable: the result of PRF-1 holds
  with every option present in the API and none requested.
- **PRF-4** Reduce the cost of independently verifying a first private copy
  on each family. Require exact bytes, final source receipt, successful close,
  bounded reads, cancellation and a stable file before native open. Measure
  verifier cost and first load separately. Never count reuse as a first load.

One run of 2.1.0 on 2026-12-30 added 145 ns (BULK), 155 ns (CMG), 55 ns (IMG) and 98 ns
(SOI). The host was not quiet, so these numbers only motivate the target. The receipt of a
release holds the measured values of that release.

## Scope

- Host: macOS 26 or later, Apple arm64, Swift 6.4.3. This is the whole scope of 3.0.
  Another host needs its own loader, its own evidence and a new release decision.
- Sharing one model card between instances is outside 3.0. The shared step
  (`setup_model`) takes 0.6 to 1.2 microseconds for the four families, and its storage
  takes 7 to 16 KB. Results are the same with or without sharing.

## Acceptance

Each requirement has the evidence below. `ABICoverageTests` fails if a requirement has no
row, or if a named test or tool does not exist.

| Requirement | Evidence |
|---|---|
| IFC-1 | `anErrorOfTheReaderReachesTheCaller`, `verify_consumer.py` |
| IFC-2 | `jacobianEntriesHoldEveryNonzeroPosition`, `verify_families.py` |
| IFC-3 | `verify_consumer.py`, `verify_capabilities.py` |
| COV-1 | `everyABIItemHasExactlyOneClass`, `release_gate.py` |
| COV-2 | `everyClassHasARequirementOrAReason` |
| OPV-1 | `operatingPointValuesMatchTheirMetadata`, `verify_capabilities.py` |
| OPV-2 | `operatingPointReadsNeedARequest` |
| OPV-3 | `nonfiniteOperatingPointValueDoesNotFailTheEvaluation`, `verify_capabilities.py` |
| LIM-1 | `limitingStatesReachTheModel` |
| LIM-2 | `standardLimitFunctionsFollowSPICE3F5` |
| LIM-3 | `missingLimitFunctionIsNamed` |
| LIM-4 | `limitingWithoutFunctionsIsRefused` |
| LIM-5 | `limitingStatesReachTheModel`, `verify_capabilities.py` |
| LIM-6 | `ConcurrentLimitBinding` |
| LIM-7 | `limitedValuesAreAnOutcomeWhileLimitingIsDisabled` |
| ARR-1 | `arrayParametersAreAssignedAndReadCompletely` |
| ARR-2 | `mismatchedArraysAreRefused` |
| DLY-1 | `delaysNameTheirNodes` |
| DLY-2 | `delaysNameTheirNodes`, `verify_capabilities.py` |
| DLY-3 | `delayObligationsAreEnforced` |
| CTL-1 | `finishAndStopKeepTheResult`, `verify_capabilities.py` |
| CTL-2 | `flagsAndNonfiniteOutputNeverPublishAnEvaluationView` |
| CTL-3 | `nodesetReachesTheModel`, `verify_capabilities.py` |
| CTL-4 | `inputFailuresNeverInheritOutcomes`, `verify_capabilities.py` |
| NAT-1 | `naturesAndDisciplinesAreReadCompletely`, `verify_capabilities.py` |
| NAT-2 | `nodeNaturesResolve` |
| NAT-3 | `inputsAndConstantEntriesAreFacts` |
| NOI-1 | `noiseParametersReproduceTheDensity` |
| NOI-2 | `noiseParametersReproduceTheDensity`, `verify_capabilities.py` |
| NOI-3 | `contextValidationAndNonfiniteSpectraNeverPublishViews`, `noiseLawValidationPrecedesEveryReader`, `tableNoiseRequiresNoiseMode` |
| RET-1 | `modelsOfOneImageKeepIndependentStateDuringConcurrentEvaluation` |
| RET-2 | `flagsAndNonfiniteOutputNeverPublishAnEvaluationView`, `everyNonfiniteJacobianPositionIsRefused` |
| RET-3 | `OSDIPrecisionTests` |
| ACC-1 | `verify_families.py` |
| ACC-2 | `optionsLeaveOtherValuesUnchanged` |
| PRF-1 | `verify_performance.py` |
| PRF-2 | `verify_performance.py` |
| PRF-3 | `verify_performance.py` |
| PRF-4 | `stagedVerificationCoversEveryByteAndCancellation`, `artifactDigestTamperFailsBeforeNativeConstructor`, `changedKeptCopiesAreRefusedAndLeftInPlace`, `compare_preparation.py` |
| PRE-1 | `mixedParameterRunsRespectScopeOrderLimitsAndFailureIsolation`, `verify_families.py` |
| PRE-2 | `laterModelsShareParameterMetadataAndKeepTheirOwnLimits`, `mixedParameterRunsRespectScopeOrderLimitsAndFailureIsolation`, `explicitPreviousStateProducesCandidateWithoutImplicitAcceptance` |
| PRE-3 | `compare_preparation.py`, `verify_performance.py` |
| IMG-1 | `verify_image_directory.py`, `verify_capabilities.py` |
| IMG-2 | `keptImageRequiresSourceTerminationAndFreshLimits`, `changedKeptCopiesAreRefusedAndLeftInPlace`, `verify_image_directory.py` |
| IMG-3 | `keptAcquisitionRechecksTheNameAfterSourceClose`, `ConcurrentLimitBinding`, `modelsOfOneImageKeepIndependentStateDuringConcurrentEvaluation` |
| IMG-4 | `compare_image_loading.py`, `verify_families.py`, `verify_capabilities.py` |

CI runs all Swift tests. `verify_families.py`, `verify_capabilities.py` and
`verify_performance.py` need compiled models that are not redistributed, so they run
locally. `release_gate.py` builds the programs from the clean commit, runs the three tools
and writes one receipt with the exact source commit, model, compiler, program and tool
hashes. It accepts no earlier receipt. A release needs its passing result. The pinned
compiler rejects array parameters, so only the C protocol fixture verifies ARR.

## Formal verification

3.0 adds one shared transition: a limit table goes from empty to one complete set of
functions and stays there until the image unloads. One process-wide lock covers the
comparison and the writes, so a load sees the table either empty or complete. No other
state takes part, and no evaluation reads the table before its own load finished.
This single critical section needs no model checking; `ConcurrentLimitBinding` tests it.
All other new values belong to one exclusively owned model. The existing lifecycle
contract stays valid.

## Preparation and observation revision

The following requirements refine 3.0 without changing the public Swift signatures,
model ABI, request version, or precision profiles.

| ID | Required behavior | Discriminating check |
|---|---|---|
| `NOI-3` | Before lending a noise result, check all densities and every white/flicker power and exponent, including unread sources. Table sources have no pair. The accessor refuses **every** non-noise mode before considering source kind. | A finite spectrum with a nonfinite second law cannot call a density-only reader. A table read in DC fails with status 24. |
| **CTL-4** | An evaluation starts with no flags, even when the previous call stopped, finished or failed. Input refusal reports no outcome. The CLI names setup and evaluation requests separately in evaluation mode. | Finish or stop, invalid input, then valid input on one model. Setup-only and simultaneous CLI requests. |
| `OPV-3` | A real operating-point array preserves each position. A nonfinite element is the JSON string `nan`, `infinity` or `-infinity`. Other elements stay numbers. Scalar and finite reports keep their representations. Request decoding remains finite-only. | Compare a mixed array with the native values, save and read again. Reject the same tokens as parameter inputs. |
| **PRE-1** | Each successful preparation publishes the entire ordered parameter snapshot. For each descriptor index publish model scope, then instance scope if declared. Preserve exact numeric values, types, array order, names, given flags and diagnostics. No operating point is a parameter. | Compare the full baseline and candidate snapshots and the independent ABI results, including the last partial batch. |
| **PRE-2** | Share immutable descriptor facts only. Read the effective value and given flag in the current session after setup. Every native range, alignment, type, string limit and caller limit still applies on reuse. No partial snapshot, borrowed address or accepted history enters the catalog. | Differing defaults/overrides, two simultaneous owners, failure followed by success, tighter string limit, explicit state trials and close. |
| **PRE-3** | Reduce the median cost of repeated preparation on each of BULK, CMG, IMG and SOI. Report first preparation, load through first evaluation, repeated evaluation and release separately. | Alternate Release processes on identical verified model bytes. Run the independent oracle outside timing. Keep PRF-1 through PRF-3 as separate gates. |

The SDK still has no authority to accept a circuit step or certify an interval or a
history from a point. No change in admission, evidence, rounding or time integration
is authorized by a faster preparation.

## Qualification and first native inspection

| ID | Owner and admission rule | Required counterexample or comparison |
|---|---|---|
| QF-1 | Every selected BSIM family binds a unique manifest ID to its known module name, index zero and exact image digest. Reject duplicate IDs, aliased selected images, missing samples and every inconsistent observation before accepting timing or point evidence. | Relabel BULK as all four families. Also change only a later sample, its index or digest. Both performance tools must refuse. |
| QF-2 | Check PRE-1 from independent native observations taken after setup and before evaluation. Compare all descriptor metadata including operating points, ordered resolved scopes and values, setup outcomes and ordered diagnostic levels and messages. | Drop the metadata table, corrupt a nested type, change an array element, insert or remove a diagnostic, or omit the final value. Each invalidates the result. |
| QF-3 | The observer and the CLI use the same evaluation options. Check the entire OSDI flag word derived from the requested context before numerical comparison. | Flip CALC_OP alone. Exercise both settings and observe the actual input flags in a model callback. |
| OPEN-1 | Reduce native inspection work on a first private image. Preserve the source and file checks of PRF-4, the native loader mode, every ABI and resource check, failure order and owner lifetime. | Compare alternating Release processes per family, with separate native loader and inspection intervals. Include the first result. Retain slow observations and distinguish SDK cost from system loader latency. |

These checks qualify the declared cases only. All input, history, precision and
independent circuit obligations of the caller remain unchanged.

## Verified image reuse

| ID | Owner and contract | Acceptance |
|---|---|---|
| **IMG-1** | The CLI can opt into the SDK's kept model images with a caller-owned private directory. A first inspect, preparation or evaluation can create the image. Precision keeps its requested staging parent and always stages the worker privately. Omission preserves the default private load. | Compare first use and reuse against private reports. Reject invalid directories and conflicting precision locations. |
| **IMG-2** | Publish only a complete, protected, independently verified file under its SHA-256 name, without overwriting another publisher. The file represents bytes only. Every acquisition still needs all original source pages, the exact terminal receipt, successful close, an independent whole-file hash, final identity and protection checks and the original COSDI admission. | Exercise simultaneous publication, tamper, changed source, tighter limits, failed close, cancellation and file replacement during the join. |
| **IMG-3** | Overlap independent checks on existing images. Join both before native admission. Source and cleanup errors remain observable. Never reuse a handle, model state, previous inputs, accepted histories or numerical evidence across acquisitions. | Preserve LIM-6, PRE-1, PRE-2, PRF-4 and QF-1 through QF-3. Check the join and competing publishers in KeptAdmission.tla. |
| **IMG-4** | Independent model requests may run in bounded separate processes under caller control. No reordering of dependent evaluations. Charge every first creation and wait for all workers. | Measure the four real models on empty and populated directories separately. Distinguish single-model latency, aggregate wall time and the existing SDK kept baseline. Verify all contexts outside timing. |

This revision preserves the default private path, the native loader flags, public
request and report formats, precision policy and all caller obligations for input
domains and history. No model compilation, automatic eviction or persistence
outside a caller-selected directory is authorized by a load.
