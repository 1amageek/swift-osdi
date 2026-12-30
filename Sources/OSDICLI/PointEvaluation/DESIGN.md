# Point Evaluation CLI Command

## Purpose and Scope

Parent: [OSDICLI](../DESIGN.md). No children. Own the S2 host-only point
preparation/evaluation CLI and its input/result serialization.

## Responsibilities and Boundaries

Compose exact artifact loading, public model preparation/evaluation and explicit
cleanup. Preserve the caller's typed parameters, simulation parameters, Kelvin
temperature, connected terminal count, active unknowns and previous state. The
CLI does not assign internal unknowns, solve a circuit or commit next state.

## Related Designs

| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [Runtime Point Evaluation](../../OSDIRuntime/PointEvaluation/DESIGN.md) | depends on | prepare/evaluate/close | Public execution owner | Borrowed views are copied only at report boundary |
| [Evaluation Values](../../OSDIContracts/ModelEvaluation/DESIGN.md) | depends on | Typed options and topology | Explicit input semantics | Active unknowns can be flow/thermal variables |
| [Library Loading](../../OSDIRuntime/LibraryLoading/DESIGN.md) | depends on | Exact artifact and lifetime | Same admission as inspect | No compiler invocation |

## Architecture

```text
exact JSON bytes -> request SHA-256 + schema version check + decoded input
 -> public exact artifact load -> prepared topology/parameter/diagnostic facts
   -> operation prepare: preparation-only report
   -> operation evaluate: check explicit M unknowns / previous state / context
      -> owned raw N F/Q, Jacobian entry values and the other results
 -> prepared close -> library close -> source close/wait -> atomic JSON save/reload
```

## Contracts and Invariants

There is one request format, schema version 3. The version is read before the other fields, so
a request of another version fails with `unsupported_schema` and not with a missing field.

| Field | Rule |
|---|---|
| `operation` | `prepare` or `evaluate` |
| `context` | Required for `evaluate`: `mode`, `timeSeconds` and, for noise, `noiseFrequencyHz`. Optional: `limiting`, `operatingPoint`, `nodeset` |
| `localUnknowns`, `previousState` | Required for `evaluate`; a preparation report gives their dimensions and order |
| `limitFunctions` | Absent or `spice3` |
| `suppliesDelayHistory` | States the obligation of the caller; absent means `false` |

Load, read and evaluation budgets are always explicit. Parameter types and scope remain
explicit. No request falls back to DC.

The report binds exact request bytes by SHA-256/byte count, repeats the decoded input and exact
model identity. `prepared` has the facts of the library and the model, and `evaluation` has the
results. `conductances` and `capacitances` follow the order of `prepared.jacobianEntries`.
`setupOutcomes` and `outcomes` name the `$finish`, `$stop` and limiting reports of the model. A
report with an outcome is successful, and the final message of the command names the outcome,
because the caller decides whether the analysis ends. A failure keeps the native `modelFlags`,
which can hold unknown bits. A nonfinite operating-point value is written as text, because JSON
has no such number. Candidate next state is not automatically accepted.

## State, Ownership, and Lifecycle

One command owns one prepared model. Report arrays are materialized only while
public evaluation views are valid. No view or native pointer is serialized or
retained. Explicit prepared close precedes library/source close. Cleanup failures
retain failure status and primary/secondary diagnostics.

## Failure, Concurrency, and Constraints

Invalid request, parameter type/scope, Kelvin temperature and vector size
exit nonzero with structured diagnostics. Native setup/evaluation and resource
failures preserve native status and setup/model flags. JSON write or round-trip
verification failure also exits nonzero. Native calls require trusted conforming
artifacts and an external process timeout; the CLI provides no native sandbox.

## Verification and Change Impact

Use the shared independently captured C manifest for real OpenVAF RC and the
single exact BSIM artifact. Compare saved/reloaded CLI F/Q/G/C, maps, parameter
facts and failure reports with public API and direct ABI evidence. Existing
`osdi inspect` remains unchanged. Schema changes require this design, README and
CLI integration evidence to be updated together.

Precision requests and reports are owned by the sibling [PrecisionEvaluation](../PrecisionEvaluation/DESIGN.md) component.

The terminal message for evaluation identifies setup and evaluation outcomes by
phase. Each exceptional real operating-point array element is a lowercase string
as defined by [OPV-3](../../../SPEC.md#preparation-and-observation-revision).
Use a report-only representation. The request decoder and equation values retain
their finite-number rules. Preserve ordering and verify the saved report by rereading it.
