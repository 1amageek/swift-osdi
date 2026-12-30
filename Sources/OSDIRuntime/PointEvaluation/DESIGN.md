# Point Evaluation

The exclusive evaluation call keeps the existing local native diagnostic
record. COSDI fills it completely on failure, including input refusals.
Swift copies the issue only on failure. An explicit temporary buffer scope
required a heap allocation on the supported toolchain and is excluded.
The C output remains zero on failure. The nonescaping view borrows only the
existing session-owned buffers. Neither the session nor a callback holds the
temporary diagnostic address. The model handle stays under its original Mutex.

## Purpose and Scope

Parent: [OSDIRuntime](../DESIGN.md). No children. Own synchronous prepared point
sessions over actual OSDI setup/eval callbacks; no circuit assembly or solver.

## Responsibilities and Boundaries

Bridge explicit model/default and instance assignments, Kelvin temperature and
connected terminals to COSDI. Copy immutable topology, parameter facts and setup
diagnostics. Expose raw F/Q, the Jacobian entries and explicit next state as scoped
views. `OSDILibrary.makeModel` prepares, and `OSDIPreparedModel.evaluate` evaluates. The
context selects the phase and the options below; `.dc` is DC and STATIC at time zero. Previous state is caller supplied; no implicit accepted-history commit.

## Related Designs

| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [LibraryLoading](../LibraryLoading/DESIGN.md) | depends on | Image lease and internal handle borrow | Image lifetime | C callbacks run outside Mutex |
| [COSDI](../../COSDI/DESIGN.md) | depends on | Atomic prepare, evaluate, metadata, destroy | Native stable buffers | No escaped Swift Array pointer |
| [ModelEvaluation](../../OSDIContracts/ModelEvaluation/DESIGN.md) | depends on | Immutable options, limits, topology and parameters | Portable facts | No native pointer authority |

## Architecture

```text
library Mutex: admit image lease
 -> lock-free C prepare with lexical input buffers
 -> immutable facts + noncopyable Sendable prepared model
 -> mutating evaluate: short pointer read under Mutex
 -> lock-free C eval -> synchronous nonescaping borrowed view
 -> C destroy -> release image lease -> library can close after its last lease
```

## Contracts and Invariants

A shared image admits any number of prepared models. Each model owns separate
native storage, so different models can be evaluated at the same time. Preparation acquires the lease before any callback. Its strong owner
keeps all library pointers alive. Preparation failure destroys unpublished native
session buffers before releasing the lease. Initializers transfer the fresh native
pointer using `sending`; no unchecked Sendable conformance is used.

The prepared model is noncopyable and Sendable. Its pointer is held by Mutex; public
mutation and Swift exclusivity own evaluation/close ordering. No second class or
per-call in-flight state duplicates this owner. Evaluation borrows caller input
spans only during the C call; C owns stable solve, state and F/Q/G/C buffers. Result
spans and diagnostic views cannot escape the synchronous consumer callback or cross
await. There is no unconditional per-evaluation String/Array materialization.
The C result record is invocation-local stack/value transport: the innermost lexical
input borrow creates and fills it, then returns an immutable copy of its pointer
fields and status. No mutable result record is captured by input closures or retained
as backing for the output spans. The output addresses belong to the native session,
whose exclusive owner remains alive throughout the consumer callback. This uses
ordinary Swift value return and does not add manual temporary allocation or extend
an unsafe pointer lifetime.

Output F/Q have raw descriptor node count N. `jacobianEntries` lists the positions that can be
nonzero, and `conductances` and `capacitances` have one value for each of them. Every other
position is zero. There is no matrix form: a caller that needs one writes each value to its
position. Inputs
have active unknown count M, including internal variables. Raw nodes retain their
units, nature and raw-to-active/ground mapping. State input and next-state output
have the advertised state count. Unknown/terminal vectors are not conflated.

## State, Ownership, and Lifecycle

| State | Owner / isolation | Release |
|---|---|---|
| Shared image and lease count | Library owner Mutex | Last lease destruction, then close |
| Native session pointer | Prepared model Mutex | Explicit idempotent close or deinit |
| Native model/instance/solve/results/state | COSDI exclusive session | Destroy before lease |
| Immutable facts | Sendable copied values | Ordinary value lifetime |

The nested `OSDIPreparedModel.State` has internal visibility so the fixed Swift
6.4 compiler can emit valid layout metadata when an importing module stores the
public noncopyable model inside its own Mutex-protected session. The stored Mutex
remains private; this visibility does not grant public state or pointer access.
The imported layout must compile and link without introducing a second owner.

Explicit close takes the pointer under Mutex, destroys it outside Mutex, then drops
the lease. Deinit destroys native storage before stored lease destruction. Closed
models reject evaluation. A failed evaluation never invokes the result consumer. An
`OSDIError` of the consumer reaches the caller unchanged, and the model stays usable.

## Failure, Concurrency, and Constraints

COSDI owns checked workspace arithmetic, setup/eval status and bounded diagnostics.
Swift preflights lexical parameter table/string allocations against caller limits;
metadata copies are cold, bounded by admitted native metadata and explicit string
limits. Cold preparation snapshots the immutable evaluation limits before the
local string-budget accumulator captures them. This keeps the accumulator's mutable
byte count separate from the borrowed options wrapper and permits Swift 6.4 Release
stack promotion without invalid ownership instructions. All budget predicates and
failure cases use the same limits; point evaluation and its allocation path are
unchanged. Parameter flags and post-setup effective values are copied without inventing
defaults. Native failures preserve model flags, setup error count/code and parameter
ID. A fatal or unknown model flag and malformed/null result ranges never become success.
All foreign callbacks, deallocation and client callbacks occur outside Mutex.

## Verification and Change Impact

[OSDIEvaluationTests](../../../Tests/OSDIEvaluationTests/DESIGN.md) executes
generated setup/eval, explicit/given parameters,
collapse/internal variables, state input, typed failures and close/lease lifetime.
Pinned-toolchain typecheck, SIL region checks and negative view-escape probes cover
the ownership seam; runtime/allocation evidence is required for performance claims.

S3 cross-module regression evidence belongs to CoreSpiceOSDI: its concrete session
stores `OSDIPreparedModel` under Mutex, then exercises preparation, point evaluation
and close. The failing compiler metadata linkage and corrected consumer build/link
are required alongside the existing native S1/S2 behavior tests; a same-module build
alone does not verify this boundary.

The Swift 6.4 Release regression additionally compiles the actual OSDIRuntime and
CoreSpiceOSDI consumer with normal optimized settings. A reduced local accumulator
reproduces the borrowed-field capture compiler assertion; preparation budget
success/failure tests verify that the immutable limits snapshot preserves behavior.

## S4 Dynamic Evaluation Contract

The context maps DC to DC|STATIC, AC to AC, transient to TRAN, explicit
initialization to TRAN|IC|STATIC, and noise to AC|NOISE with CALC_NOISE. All request
F/Q/G/C.
Native previous state and Q/integrator history remain separate. Every trial uses
caller-provided accepted state and returns a candidate without committing it.

Prepared noise facts copy descriptor identities and raw endpoints under the same
library lease. Noise evaluation loads PSD for the explicit frequency immediately
after the same model callback. The scoped density span is empty in other modes.
The optional maximum timestep comes from this call's fresh native bound slot;
absent offset or positive infinity means no bound, finite positive values mean
seconds, and other values fail. Neither a result view nor native pointer escapes.

The same exclusive Mutex-backed noncopyable owner serializes all operations.
Callbacks and native destruction remain outside locks. No new accepted history,
heap owner or per-call allocation is introduced. Workspace includes a stable PSD
buffer sized by admitted descriptor source count. Analytic mode/time/IC/noise and
state controls, all four exact model families, Debug/Release consumers and scoped
allocation measurements own the new evidence.

### Options of one evaluation

[SPEC.md](../../../SPEC.md) owns the requirements. Each option is off by default, and none
changes a value that it does not concern.

| Option or read | Native effect | Failure |
|---|---|---|
| `limiting: .initializing`, `.enabled` | ENABLE_LIM with both limiting corrections; `.initializing` adds INIT_LIM | The library has a limit table and was loaded without limit functions |
| `includesOperatingPoint` | CALC_OP | Reading a value without the request |
| `isNodeset` | ANALYSIS_NODESET | Any mode except DC and transient initialization |
| `noiseParameters(at:)` | Reads the validated pairs of this noise evaluation | Another mode |

`outcomes` states limited values, `$finish` and `$stop`. These results keep their values.
`operatingPointValue(at:)` reads native storage on demand and returns a nonfinite value as
it is. `delay(at:)` returns seconds. Preparation of a model with delays requires
`suppliesDelayHistory`, because the caller owns the waveform and the delay equation.

### Cost of one evaluation

The finite tests took about half of the time that the SDK adds. The test of the Jacobian now
multiplies each value by zero and keeps eight independent sums, which saved 16 to 32 ns for
the four families. A test of the exponent bits, and an error record inside the evaluator
that only a failure reads, made evaluation slower and are not used. Cached residual
addresses and removal of the Mutex changed nothing measurable. [verify_performance.py](../../../Tools/OSDIPerformanceVerification/verify_performance.py)
owns the current numbers.

Cold metadata snapshots validate the node-info presence bit and copy it into
`OSDINodeInfo.hasReactiveResidual`; the [portable structural contract](../../OSDIContracts/ModelEvaluation/DESIGN.md#reactive-residual-presence)
owns its meaning. No per-evaluation path, buffer, owner or lease changes. Existing
exact-revision performance evidence remains historical; its unchanged hot-path
premises can be reused separately from consumer changes using the new fact.

## Precision Composition

The optional precision lane is owned by [Precision Execution](../PrecisionExecution/DESIGN.md).

The prepared model retains immutable original preparation and image identity only
for precision snapshot admission. This cold metadata prevents combining a program
with a different configuration/image/descriptor. Ordinary evaluate, state buffers,
foreign storage addresses and close ordering are unchanged.

## Ordered snapshot construction

[PRE-1 through PRE-3](../../../SPEC.md#preparation-and-observation-revision) apply.
A descriptor orders instance parameters first, model parameters next and operating
points last. The catalog validates these boundaries once and retains the operating
points and the ordered scalar-run / individual-value schedule. It owns no model
addresses. The resolved count is parameter count plus instance parameter count.
Each numeric batch reads both relevant scopes before proceeding to the next index.
Single strings and arrays use immediate, checked copying. Model and instance
values, effective flags, diagnostics, collapse maps and histories never enter the
shared plan. No truncation or alternate evaluation follows a failed read.

The native boundary borrows initialized, correctly aligned, fixed-size inline Swift
storage solely during a synchronous call. It stores one pair of typed numeric
records per parameter. The slice count bounds every write. The caller checks the
status before reading, appends only the returned range, and releases storage at
scope exit. No raw pointer escapes or participates in the catalog, no cross-thread
sharing occurs and no heap allocation is required for transfer. The final value
array is owned independently by each prepared model.
