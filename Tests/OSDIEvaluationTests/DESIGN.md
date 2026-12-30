# OSDI Point Evaluation Qualification

## Purpose and Scope

Own S2 native behavioral evidence for preparation and raw F/Q/G/C point evaluation.
Parent: [swift-osdi](../../DESIGN.md). Children: [fixtures](Fixtures/DESIGN.md)
and [support](FixtureSupport/DESIGN.md). This target supplies no circuit solver or
claim of complete compact-model physical qualification.

## Responsibilities and Boundaries

Compare the public Swift API and CLI with a separately compiled direct-ABI C oracle.
The oracle includes only the pinned OSDI header and never links COSDI or imports the
production mapper. Every BSIM observation uses the same selected full-residuals artifact, with its
explicit `OSDI_BSIM_SHA256` checked before loading. The prior `6eced9dd` artifact is
retained only as a failed baseline, never full-residual qualification. Previous raw
references are input seeds only. Every qualified generated VA model is compiled
with the explicit `--full-residuals` profile. The original points request F/Q/G/C with DC
and STATIC at time zero. `OSDICapabilityTests` owns limiting, operating-point values,
arrays, delays, outcomes, natures and noise parameters of [SPEC.md](../../SPEC.md), and
`ConcurrentLimitBinding` owns concurrent loads of one image.

## Related Designs

| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [Runtime](../../Sources/OSDIRuntime/DESIGN.md) | verification target | Preparation, shared image, scoped views | Actual native execution | No implicit state acceptance |
| [Contracts](../../Sources/OSDIContracts/ModelEvaluation/DESIGN.md) | verification target | Typed options, topology, parameters | Portable boundary | Raw descriptor order |
| [Fixtures](Fixtures/DESIGN.md) | child | Actual Verilog-A programs | Analytic and feature evidence | Compiler syntax must be exercised |
| [Support](FixtureSupport/DESIGN.md) | child | Isolated serialized capture | Immutable independent references | No S1 fixture sharing |
| [Oracle](../../Tools/OSDIEvaluationVerification/DESIGN.md) | depends on | Direct ABI capture and finite differences | Independent expected values | Same exact artifact and flags |

## Architecture

```text
pinned native artifact + explicit requests -> independent C ABI process -> frozen JSON
same artifact + same requests -> artifact-backed public API / CLI -> compare all raw values
analytic RC / full-active finite differences -> independent Jacobian discrimination
```

## Contracts and Invariants

Nineteen actual-model input points include nonzero BSIM N1/N2 and a small internal
auxiliary whose F/Q coefficients depend on physical bias. All original 608 finite-
difference checks are retained; the added points bring the total to 1204. A separate
default-profile compilation of that same auxiliary source must reproduce the old
pruning failure and is excluded from qualified positive points.

Raw N-element F/Q, the Jacobian entries expanded to the row-major N*N G/C of the reference, descriptor node order, dense collapse map,
parameter values/types/scopes/aliases/given flags and temperature are compared.
Topology inputs use the independent oracle's active ordering, including all surviving
internal unknowns. Collapsed finite differences perturb only alias-consistent active
coordinates and compare independent incidence contractions. Final Jacobian counts
are not upper bounds for advertised pre-optimization capacities.

Prepared owners block library close; views cannot escape; close and repeated
point evaluation do not silently accept candidate state. Wrong dimensions, types,
scopes, duplicate aliases, nonfinite values, native initialization failures and
resource constraints must remain explicit failures.

A held prepared owner keeps concurrent metadata reads valid while every close
attempt refuses with `libraryInUse` and further models can be prepared. The evaluation callback
reenters those same operations synchronously, proving client code executes outside
the owner mutex. The library closes after the last model closes.

## Failure, Concurrency, and Constraints

One serialized suite and an actor-owned preparation task isolate S2 fixture resources.
Every compiler/oracle child has a thirty-second bound. Setup is measured before the
full capture and all source/compiler/binary/request identities are recorded. Required
compiler/artifact inputs come from explicit environment paths; missing inputs fail
setup rather than skip or fetch substitutes.

## Verification and Change Impact

Root owns Native, sanitizer and CLI integration execution. Analytic and finite-
difference checks supplement exact-artifact independent comparisons; they do not
establish interval inclusion or arbitrary-model accuracy. Changes to flags, node
mapping, parameter scope, string ownership or native lifetime invalidate associated
captures and regressions.

## S4 Dynamic Evidence

Dynamic tests distinguish mode/time/IC, white/flicker PSD, raw ground endpoints,
fresh bound values, invalid context/PSD/bounds and explicit state retry. A generated
analytic source and negative C protocol images test actual callbacks. Four exact
model artifacts receive fresh AC/TRAN/noise API comparisons and CLI round trips.
Existing S1/S2 counts and defaults remain regression requirements.

Reactive-row metadata tests own ABI sentinel/present discrimination and conservative
manual defaults. Protocol Q depends on absolute time and accepted state while C is
zero, so sampled derivative inference cannot satisfy the metadata contract.

## Precision Execution

`OSDIPrecisionTests` owns scoped shared-slab views, exact worker acquisition,
helper failure/cancellation and close behavior. `ProtocolFixtureCache`
builds the tracked C transport oracle; it does not qualify arithmetic.
`failedWorkersPublishNoViewAndRetainNoChild` separates startup from the targeted
IPC/evaluation failure. Transport mode 1 exits with the arena code before ACK;
mode 2 deliberately never ACKs and retains its exact 200-ms startup timeout.
The remaining modes ACK before their exit, protocol, evaluation-timeout or
malformed-output behavior. They and mode 1 use the existing success fixture's
two-second startup allowance so unrelated launch latency does not replace the
intended failure. Every evaluation still has the original 100-ms deadline.
Startup refusal remains valid only for modes 1/2 with their original expected
resource/timeout issue types. Mode, issue code, exit and signal diagnostics must
identify a failed premise; no successful view or retained child is permitted.
`OSDI_PRECISION_MODEL`, `OSDI_PRECISION_WORKER` and
`OSDI_PRECISION_SEMANTIC_SHA256` and `OSDI_PRECISION_NUMERIC_PROFILE_SHA256` bind the actual compiler compound-default fixture
and statically linked numeric helper. Tests discriminate binary64-folded defaults,
sub-ULP coordinates, scoped explicit primitive facts and original ordinary-model
usability after precision failure. Independent interval arithmetic and all-family
qualification remain owned by the numeric/compiler and composition tests.

## Completion Regression Matrix

`OSDIDynamicEvaluationTests` consumes the explicit exact family manifest, rather
than inferring support from descriptor names. Every available real-device case is
compared with the independent direct-ABI oracle in DC, AC, transient initialization,
transient and two noise frequencies. The matrix checks all raw F/Q/G/C, PSD,
next-state, flags and fresh bounds, parameter given/readback and collapsed topology.
Representative polarity, self-heating and internal-node points additionally sample
every active Jacobian column using coarse/fine central differences inside the
public evaluator. Quotients use the actual representable perturbation width.
The numeric resolution floor uses `gamma(n+2) / width` times the L1 conditioning
scale of raw equations sharing the same residual unit: raw residual magnitudes
plus `sum(abs(Jraw_ij) * max(1, abs(x_j)))`. It retains equation/incidence cancellation
and a nonzero scale for converged zero-residual equations. The coarse/fine difference
estimates truncation separately; neither quantity encloses arbitrary model-internal
rounding or establishes physical accuracy. Each point reports observable and
resolution-limited channel counts. Channels below the numeric floor receive no
independent finite-difference derivative claim; every channel retains exact
independent direct-ABI F/Q/G/C comparison. Existing S2 pruning discrimination and
its 1204 independent checks remain unchanged.

Every advertised `soi101` library is included when the combined manifest supplies
it; absence of actual cases fails coverage rather than silently dropping the
library. SOI 101 PD, DD and private thermal/internal configurations receive the
same complete raw ABI/context comparison, with both polarities represented in the
finite-difference selection. The prior SOI 4.7.0 cases remain distinct compatibility
regressions and do not substitute for the SOI 101 artifact.

SOI 101 DD-forward seeds have `e = b = VFBB = 0`. Their source's flatband
potential uses `abs(vgfbb) < limit_sb`, where
`vgfbb = (devsign * (e - bi) - VFBB) / nVt` and
`limit_sb = 1e-7 * (1 + gam / RT / sqrt(2))` (official source SHA-256
`cba0d2de068e86b026d9580c9d8ab78f592ccc3d9dc8efb98fb5d67182be0a87`,
lines 4106, 4239, 4251, 4274 and 4314–4320). The default parameters put its
physical half-width near `3.88e-7 V`. The general `2^-16/2^-17` perturbations
cross that branch and therefore cannot estimate the derivative of the local
expression. Only the mapped `e`/`b` directions of these two exact fixtures use
`2^-22/2^-23`; remaining points, directions and error estimates are unchanged.
A separate direct-ABI sweep over `2^-8` through `2^-25` discriminated the branch
transition, and the local pair corroborated all 48 active G/C entries for those
directions. This is a local fixture observation, not a global continuity or
compact-model physical-accuracy claim.

`OSDIRealModelPrecisionTests` binds each original request, program/setup and
independently checked 512-bit F/DeltaQ reference receipt. It executes the actual
public Swift session using the currently selected exact worker/profile, compares
all eight output slabs and preserves the distinction between certified F/DeltaQ
and approximate G/C. It verifies failure/close/cancellation publish no borrowed
view and do not consume the separate ordinary model. Evidence hashing and result
materialization are cold test boundaries, not claimed hot-path zero-copy behavior.

## Smooth-Box Range Verification

`OSDIPrecisionRangeTests` owns the public version-2 range-session contract, separate
from existing compensated-point tests. It uses the actual generic numeric worker
and a small retained instruction program with source-faithful nonlinear F/Q and
spatial derivative roots. Closed-form bounds over nontrivial complete boxes,
normalized twofold endpoints and explicit time boxes discriminate endpoint-only,
midpoint and point-DeltaQ substitutes. Time dependency is retained as a fact, not
silently converted into a spatial derivative claim.

The companion [worker verification](../../Tools/OSDIPrecisionVerification/DESIGN.md)
owns direct IPC arithmetic/regularity and C process checks. Demanded floor/switch,
abs/min/max ties and elementary domain faces must refuse the entire view; equal
numeric singleton inputs do not prove expression identity. Invalid boxes, contexts,
operation mismatch, alias topology, budgets, cancellation and retained cleanup
exercise the same exclusive owner and fixed slabs. Existing point tests remain
unchanged and required. Local analytic fixtures do not qualify compact-model,
entire-history or causal-circuit behavior.

## Standalone Selection

The [standalone verification contract](../../Tools/OSDIStandaloneVerification/DESIGN.md)
owns selectors and fixture preparation. Protocol-only state, flags, diagnostics,
noise, reactive metadata and precision transport tests use `ProtocolFixtureCache`
without compiling VA models or capturing BSIM finite differences. Selected actual
model tests retain all existing assertions and explicit required inputs. The dynamic
family manifest accepts current SOI 101 without a legacy SOI artifact, while every
supplied legacy case still runs. The original legacy four-family precision receipt
regression has its own explicit selector; its CoreSpice-prefixed evidence schemas
are external receipt formats, not a package/runtime dependency.

`OSDIPrecisionChartTests` uses the qualified real worker and the explicit `OSDI_CHART_FIXTURES` manifest to test protocol-3 borrowed views and decision tapes. Tests distinguish actual equality values from finite formula closure, reject wrong setup binding/shape/operation before submission, enforce session-cumulative work and steps, and verify tape/capacity/undefined-formula/cancel failure atomicity. A deliberate staging-directory removal tests preservation and retry of the complete chart-primary/cleanup error chain. Existing point/range suites retain their original regression ownership.

Exact-infinity falsifiers cover both primitive signs, an OPTBARRIER copy, explicit primitive constant indices, replay at another finite point and refusal of an incompatible closure tape. A finite `DBL_MAX*DBL_MAX` guard operand must fail binary64 projection while its selected F/Q/G/C remain finite. `ChartForgeryWorker.c` is an invalid-response generator only: finite-kind infinity, NaN masquerading as a primitive, out-of-range/wrong-sign/finite-leaf provenance and nonfinite output planes must all fail parent protocol validation. It never supplies numerical qualification evidence.

The old-worker no-fallback test requires refusal before chart callback publication. A legacy point-only transport oracle may send ready without checking its protocol; that path must receive a real chart request and fail complete chart response validation. A version-checking old worker must fail at startup. Neither path may publish a chart result. Actual worker unknown-version startup refusal remains owned by `ChartWireTests`.

## Complete Decision Cover Runtime Evidence

The [cover qualification tools](../../Tools/OSDIPrecisionVerification/DESIGN.md#complete-decision-cover-qualification) own exact source/checker and malformed-wire evidence. `OSDIPrecisionDecisionCoverTests.swift` owns public complete-only protocol/session/borrow/lifetime/failure behavior through the real worker; `OSDIPrecisionDecisionCoverValueTests.swift` owns portable capsule/limit validation. No root or physical flow authority is inferred.
