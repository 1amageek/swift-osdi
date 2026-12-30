# Evaluation Cost Verification

## Purpose and Scope

Own the evidence for the time and the allocations that the SDK adds to one evaluation.
Parent: [swift-osdi](../../DESIGN.md). [SPEC.md](../../SPEC.md) owns the limits (PRF-1 to PRF-3).

## Responsibilities and Boundaries

`PerformanceProbe` is a separate package that uses only public products. `DirectABI` calls
the same model callbacks in C without COSDI. It copies the unknowns and clears the Jacobian
buffers, because every caller of the ABI must do this. It tests no value, so the finite
tests of the SDK count as added time.

## Architecture

```text
one process -> 101 rounds of 2000 evaluations, SDK and direct in alternating order
            -> median SDK time - median direct time = added time
five processes -> median added time of each family -> compare with the limit
```

## Contracts and Invariants

Both sides must return equal residuals at one point, or the probe fails. Allocations are
counted with the logger of the system allocator during 1000 evaluations. A deliberate
allocation must be counted too, or the measurement is refused.

Run the measurement without other work on the host. `verify_performance.py` records the load
average but does not judge it. Added times vary by about 10 ns between runs, so a smaller
difference between two versions needs alternating runs of both programs.
