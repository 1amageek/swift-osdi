# Native Device Evaluation

## Repeated point admission

Each call owns an output and diagnostic record. The bridge initializes a
complete result on success. Failure initializes the diagnostic and clears the
view. Swift reads only the record selected by status. Stack pointers do not
escape. All state channels remain explicit.

Classify binary64 exponent bits for every Jacobian entry. Read only complete
vector groups from both G and C. Each has the prepared length and is owned by
the current evaluator. Reduce the nonfinite masks and check all remaining
elements using the same scalar rule. Preserve input bits, failure code, field
and ordering relative to other channels. Require no fast math, padding, new
allocation or omitted channel. Prove the exponent and partition laws before
implementation. Exercise first, last, interior and tail failures in both arrays.

## Purpose and Scope

DeviceEvaluation is a child of [COSDI](../DESIGN.md), with no children. It owns one
prepared native OSDI 0.4 model/instance and bounded, stable point-evaluation buffers.
It supplies no solver, circuit assembly, integration algorithm or model equations.

## Responsibilities and Boundaries

Use the admitted library and unchanged upstream descriptor directly. Swift holds
a lease on the materialized native image for the entire C
context lifetime. C never closes that library. Model callbacks run outside Swift
owner locks, with a stable C logger and the evaluator as their opaque handle.

## Related Designs

| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [COSDI](../DESIGN.md) | parent | Public C boundary | Native module composition | No public upstream structs |
| [Loading](../Loading/DESIGN.md) | depends on | Admitted descriptor and library lifetime | Structural validation | The caller retains a lease |
| [Public header](../include/COSDI.h) | public contract | Prepare, metadata, evaluate and destroy | C/Swift boundary | Views are bounded borrows |

## Architecture

```text
admitted library + Swift lease + explicit options
  -> owned parameter/simulation strings and stable zeroed storage
    -> parameter access SET -> setup_model -> setup_instance
      -> checked setup outcomes -> collapse map -> raw Jacobian pointer binding
        -> prepared evaluator
          -> explicit active unknowns + previous states
            -> fixed native eval -> raw F/Q/G/C + next states
              -> scoped result view -> destroy -> release Swift lease
```

## Contracts and Invariants

Preparation is atomic: every failure destroys private C storage, and only a fully
prepared evaluator is published. Real, int32 and string assignments use
canonical names or aliases and exact case. Duplicate assignments in the same
scope, ambiguous names, type mismatches, operating-point writes and arrays of a
different length are explicit failures. An array assignment writes every element. Model scope includes model parameters and instance defaults;
instance scope admits only instance parameters. Native access SET records given
bits. Model setup precedes instance setup, which receives positive finite ambient
Kelvin and an explicit connected-terminal count. Numeric/string simulation values
are explicit; no gmin or other simulation parameter is inferred. Prepared reads
report resolved values and both model/instance given flags.

Each evaluation requests resistive/reactive residuals and Jacobians. The context adds the
analysis flags, limiting, the operating point and the nodeset condition. A model with
absdelay entries is prepared only if the caller declares that it supplies the delay
history. Previous
state input has exactly the descriptor state count. Each call copies it into both
native previous and next buffers, preserving untouched slots; next state is an
output and is never implicitly committed. State indices are initialized to their
identity mapping. A model calls its limit functions only when ENABLE_LIM is set, and a
request for limiting is refused unless [Loading](../Loading/DESIGN.md) bound them.

Collapse mapping is deterministic: ground wins, otherwise the lowest raw node is
the representative; active representatives receive dense indices in ascending raw
order. Public mapping entries are dense indices or UINT32_MAX ground. Native solve
index zero is ground and other indices are public dense index plus one. Input
contains all active unknowns, including internal ones, without inferred values.

F and Q are raw descriptor-node vectors read from validated optional offsets;
absent ABI residual fields are exactly zero. The native Jacobian loaders add
through stable bound pointers, with reactive alpha one, into one value for each
position that the descriptor declares. Repeated descriptor entries share the value
of their position. Preparation publishes the unique positions in ascending
row-major order. The values are zeroed before each additive load. No matrix
is stored, so memory and time do not depend on N squared. These raw
values are not circuit-assembled results; the separate map defines their relation
to active unknowns. Names, units, nature references and flow tags preserve native
metadata. Packed array-writer capacities and ordering are not used for evaluation.

## State, Ownership, and Lifecycle

The C context owns all shim allocations: model/instance, solve, raw results,
previous/next states, collapse working arrays, copied strings, simulation arrays
and bounded diagnostics. Their addresses remain stable until destruction. Input
borrows last only for a call; result/diagnostic views expire on the next evaluator
operation or destruction. Native metadata borrows require the library lease.
Destroy frees shim allocations and performs no model callback or dlclose.

## Failure, Concurrency, and Constraints

Every native setup result is inspected; allocated init-error arrays are freed on
all paths. The structured error preserves model flags, error count and first native
code/parameter identity. A fatal or unknown model flag, nonfinite consumed output or
diagnostic-budget exhaustion rejects publication and clears the output view.
The finish, stop and limited flags are outcomes of a successful evaluation; setup accepts
only finish and stop. A nonfinite operating-point value is no failure, because it takes no
part in the equations. Logger
messages are copied into bounded diagnostic storage and freed unless LOG_FMT_ERR
marks static formatting-failure text. No Swift callback crosses the native frame.

Workspace arithmetic is checked before allocation or multiplication; diagnostic
and string sublimits are included in the workspace budget. Native generated code
is trusted executable code and can allocate internally before returning; these
native allocations cannot be preemptively capped by the shim's allocation budget.
The caller serializes the operations of one evaluator and retains its lease.
Several evaluators can share one library, and their operations can run at the same
time. Each evaluator owns its model, instance, state and result storage. The shared
image has one mutable slot that this module writes, the logger. It is written once
with an atomic exchange, because every evaluator binds the same function before its
first callback. Loading writes the limit table before any evaluator exists. OSDI keeps all other mutable model data in the model and instance
blocks; a library that writes other global data is outside this contract.

## Verification and Change Impact

[OSDIEvaluationTests](../../../Tests/OSDIEvaluationTests/DESIGN.md) owns the
consumer regressions; the [independent oracle](../../../Tools/OSDIEvaluationVerification/DESIGN.md)
owns direct-ABI and finite-difference evidence.

Real generated RC and BSIM-BULK 107.2.1 fixtures own setup/eval compatibility,
typed assignments, collapse mapping, scalar outputs and raw Jacobian behavior.
Independent raw-C, analytic RC and finite-difference evidence own numerical
qualification. Failure fixtures own setup errors, return flags, nonfinite values,
mismatched arrays, missing delay history and budget refusal. Native sanitizer checks own buffer,
callback and lifetime paths. Changing the profile, mapping or output axes requires
Swift contracts, CLI and independent verification to change together.

Pinned source authority is OpenVAFReloaded commit
`fdf2522b70f42793f64b1c72f0195c96dea0cc19`: `osdi/src/access.rs` (SET/given scopes),
`setup.rs` (model/instance order and errors), `stdlib.c` (errors/logging/state),
`eval.rs` (flags and state indices), `load.rs` (additive pointer loaders), and
`hir_lower/src/expr.rs` (limiting gate).

## S4 Dynamic Native Boundary

A typed context selects the analysis bits and absolute seconds. The original C
entry point forwards to the unchanged DC profile. Noise alone requests CALC_NOISE
and calls load_noise at the positive finite context frequency after that eval.
Preparation allocates one stable density buffer through the checked workspace
allocator. The signed-power conversion below owns publication of source PSD.
The result publishes zero noise count outside noise mode. Before every eval the
optional bound-step slot is reset to positive infinity to prevent stale limits.
After success its positive finite value or no-limit is returned. Invalid limits,
PSD, flags, diagnostics, dimensions and context clear the output view and fail.

The upstream ABI remains unchanged. The noise-info C accessor returns admitted
name/type/raw endpoints; source units are derived from residual node metadata.
General Verilog-A hidden-state or delay support is not inferred. Caller-owned
accept/reject history and external foreign-code allocations remain outside scope.

### Signed Power Conversion

The public noise buffer contains fixed-bias, small-signal source PSD rather than
raw signed `load_noise` output. Every raw value must first be finite; then `fabs`
converts it in place to nonnegative source PSD, including canonical positive zero.
NaN and either infinity reject the evaluation with `noise_density` and leave the
output view cleared. The same prepared buffer is reused without another allocation
or copy. F/Q/G/C, candidate state, source metadata, and all other modes are unchanged.
The caller still owns transfer-function application and circuit noise assembly.
Periodic and time-domain noise require a separate modulation/history contract.

| Source authority | Relevant contract |
|---|---|
| [Accellera Verilog-AMS 2023, section 4.6.4.2](https://accellera.org/images/downloads/standards/v-ams/VAMS-LRM-2023.pdf) | The noise power arguments have no nonnegative-first-argument constraint. |
| [Coram, McAndrew, Gullapalli, and Kundert, *Flicker Noise Modeling in Verilog-A*, pages 6-8](https://kenkundert.com/docs/flicker-noise.pdf) | Signed noise modulation preserves polarity information, including BSIM-BULK's `sigvds` case. This does not imply periodic-noise support here. |
| [ngspice OSDI consumer, commit a1210a257d61b0c7c5e83221b0e49b6f72a55395, line 130](https://github.com/imr/ngspice/blob/a1210a257d61b0c7c5e83221b0e49b6f72a55395/src/osdi/osdinoise.c#L130) | The independent small-signal consumer applies `fabs` to source power before multiplying by transfer magnitude squared. |

The consumer regression compares public PSD against the magnitude of independently
observed finite raw OSDI noise, including the BSIM-BULK reverse-bias signed source.
Protocol fixtures distinguish negative finite power, positive/negative zero, and
nonfinite rejection; the oracle retains raw signed values. The ordinary phase
comparisons also verify unchanged F/Q/G/C, state, source identity, and mode counts.

The node-info accessor exports `has_reactive_residual` as 0/1 directly from the
admitted raw node offset sentinel. Loading already validates every present offset.
Its meaning is owned by [Model Evaluation](../../OSDIContracts/ModelEvaluation/DESIGN.md#reactive-residual-presence).
This cold inspection does not change raw evaluation or allocate native storage.

## Precision Composition

The ordinary evaluator and its metadata path remain unchanged by S4D execution.
[PrecisionProcess](../PrecisionProcess/DESIGN.md) owns the separate helper transport
and cleanup boundary; [CompilerPrecision](../CompilerPrecision/DESIGN.md) owns the
optional program format. No child process is hidden inside ordinary evaluator
destruction.

## Prepublication checks and parameter batches

Clear outcome flags before input checks. After a successful noise callback, validate
every density first. When any analytic source exists, load the laws once into the
already allocated buffers. Validate power and exponent for each non-table source
before setting noise readiness. Table slots are unspecified and never consumed.
A failed call lends no output. No extra callback occurs for other modes.

The numeric batch borrows initialized, nonoverlapping caller storage. Its length
bounds both descriptor iteration and output writes. Check the range by subtraction
before addition. Use the original checked access routine per scope and copy only the
declared numeric type. Return on the first failure and discard the whole batch.
The caller owns the output lifetime, the model lease covers all native reads, and
no address survives the call. The C descriptor and storage remain immutable in size.
