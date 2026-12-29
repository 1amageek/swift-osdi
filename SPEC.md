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

### Coverage

- **COV-1** Every macro, structure field and exported symbol of the pinned `osdi_0_4.h`
  has exactly one class in [the coverage table](Sources/COSDI/ABI/Coverage.json).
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
  offers the standard functions as an explicit choice and never installs them silently.
- **LIM-3** Loading with limit functions fails if the model declares a name or an argument
  count that the chosen set does not have. The error names the function.
- **LIM-4** A request for limiting fails if the model has a limit table and the library was
  loaded without limit functions.
- **LIM-5** The result states whether the model limited a value, and gives the resistive
  and reactive limiting corrections. Limiting is not a failure.
- **LIM-6** Limit functions are pure: no shared mutable state. Bindings are complete before
  the library is published and do not change afterwards.

### Array parameters

- **ARR-1** Real, integer and string arrays can be assigned and read back completely.
- **ARR-2** An assignment with a different length or element type fails. The SDK never
  truncates, pads or converts.

### Delay

- **DLY-1** The prepared topology lists each delay: input nodes, output node, and whether a
  maximum delay exists.
- **DLY-2** Each result gives the current delay and the maximum delay in seconds.
- **DLY-3** The caller owns the delayed waveform and the equation of the output node. The
  prepared model states this obligation. Preparation succeeds only if the caller declares
  that it provides delay history.

### Simulation control

- **CTL-1** `$finish` and `$stop` are outcomes of a successful evaluation. The result keeps
  its values and states the request.
- **CTL-2** `$fatal`, a logged error and an unknown flag remain typed failures without a
  result.
- **CTL-3** The caller can select the nodeset analysis.

### Physical descriptions

- **NAT-1** The caller can read each nature and discipline: name, parent, derivative and
  integral nature, domain and attributes, including `abstol`.
- **NAT-2** Every nature reference of a node resolves to such a description or states that
  none exists.
- **NAT-3** Model inputs and constant Jacobian entries are public structural facts.

### Noise

- **NOI-1** Sources state their type: white, flicker or table.
- **NOI-2** The caller can read the density at a frequency, or the power and exponent of
  the sources that the ABI describes that way.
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
- **ACC-2** Every request option (limiting, operating point, matrix layout) leaves the
  values that it does not concern bit-identical.

### Performance

The time inside the model belongs to the model. The SDK owns the time around it.

- **PRF-1** One evaluation with the entries layout takes at most 1.10 times the direct ABI
  call, as a median, for each of the four families.
- **PRF-2** Repeated evaluation performs no heap allocation in the SDK.
- **PRF-3** An unused option costs no measurable time.

The 2.1.0 baseline for PRF-1 on 2026-12-30 is 1.13 (BULK), 1.13 (CMG), 1.03 (IMG) and
1.07 (SOI). PRF-2 holds as unchanged live blocks; 3.0 must count allocations.

## Scope

- Host: macOS 26 or later, Apple arm64, Swift 6.4.3. This is the whole scope of 3.0.
  Another host needs its own loader, its own evidence and a new release decision.
- Sharing one model card between instances is outside 3.0. Each prepared model owns its
  model data. Results are the same; only memory and setup time differ.

## Acceptance

| Requirements | Evidence | Where |
|---|---|---|
| COV | `ABICoverageTests` compares the header with the table | CI |
| OPV, LIM, DLY, CTL, NAT, NOI | C protocol fixtures: success and failure | CI |
| OPV, LIM, DLY, CTL, NAT, NOI | Models from the pinned OpenVAF compiler against a direct ABI call | Local receipt |
| ARR | C protocol fixture only. The pinned compiler rejects array parameters | CI |
| RET | Existing suites, Address Sanitizer and Thread Sanitizer | CI and local |
| ACC | `verify_families.py` for four families, 36 cases, all contexts | Local receipt |
| PRF | Alternating direct and SDK runs in one session on a quiet host | Local receipt |

All rows are required for the release. Local receipts exist because the compiled models
are not redistributed. They bind the exact source commit, model, compiler and tool hashes.
A missing receipt blocks the release.

## Formal verification

3.0 adds no lifecycle state and no new concurrent transition: limit bindings are complete
before publication (LIM-6), and all new values belong to one exclusively owned model.
The existing lifecycle contract stays valid, so no new model checking precedes the
implementation. A design that needs a mutable binding after publication must return to
this step first.
