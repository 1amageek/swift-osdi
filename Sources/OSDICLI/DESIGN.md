# OSDI CLI

## Purpose and Scope

Parent: [package](../../DESIGN.md). Children: [Inspection](Inspection/DESIGN.md),
[PointEvaluation](PointEvaluation/DESIGN.md), and [PrecisionEvaluation](PrecisionEvaluation/DESIGN.md).
Own the single host executable `osdi` and its subcommand composition.

## Responsibilities and Boundaries

Dispatch `inspect`, `evaluate` and `precision`, report invalid command selection as
structured failure and exit nonzero on command failure. Each child owns its
request/report schema and invokes public Runtime contracts. Model physics,
compilation, circuit solving and accepted simulation history remain external.

## Related Designs

| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [Runtime](../OSDIRuntime/DESIGN.md) | depends on | Artifact admission, preparation, evaluation, close | Native execution owner | Preserve cleanup failures |
| [Contracts](../OSDIContracts/DESIGN.md) | depends on | Values, budgets and diagnostics | Caller inputs | No default identity or unknowns |
| [Inspection](Inspection/DESIGN.md) | child | Schema 2 request/report | Metadata | No model evaluation |
| [PointEvaluation](PointEvaluation/DESIGN.md) | child | Point schema 3 | Preparation and raw point results | No circuit solution |
| [PrecisionEvaluation](PrecisionEvaluation/DESIGN.md) | child | Precision schemas 1/2 | Explicit isolated precision requests | Exact worker/profile required |

## Architecture

```text
osdi <subcommand> --request INPUT --output REPORT
 -> command-owned decoding -> public Runtime -> typed result or failure
 -> owned JSON report -> success status -> composition-owned process exit
```

## Contracts and Invariants

Each subcommand owns its JSON format. `OSDIRequestFormat` reads the version of an inspection
or point request before its other fields, so an earlier format fails with `unsupported_schema`.
Only the executable composition root exits the process. Child commands return a
success flag after report handling and explicit cleanup. Root and command help
must succeed; absent/unknown commands and invalid options fail. Ordinary command
products have no GMP/MPFR link dependency and never install a compiler.

## Failure, Concurrency, and Constraints

One command owns one process invocation. Model calls retain the Runtime's native
trusted-code constraints. External callers supply process deadlines. Invalid
command selection emits JSON on stderr with reason `invalid_command`.

## Verification and Change Impact

Tracked CLI verification executes each command with real native fixtures,
persists and reloads success/refusal reports, checks exit status and exact input
binding, exercises real precision IPC and confirms output storage cleanup. The
public consumer verifies the same point API and CLI output. The root package's
next-major migration contract owns removal of the old executable names.

## Explicit model storage

The optional trailing pair `--image-directory DIR` selects an existing absolute
directory owned by the caller with owner-only access. The caller protects the
parent path from replacement and keeps reports outside the image directory.
Reject a symlink as the final directory, a conflicting output location, and
a precision staging directory other than the one in the request. No inferred
cache location. Inspect, evaluate (including prepare) and precision all pass
the same policy to the native model loader. The worker uses its original
private materializer. JSON identities and numerical inputs remain unchanged.

Use independent processes with bounded caller parallelism for independent
models. One request can directly evaluate while populating an empty directory.
A separate inspect can populate it earlier, in which case its cost belongs to
preparation. Retain each command's exit and report. No batch succeeds if any
command fails. Image storage outlives every individual command and the caller
removes files only after users have drained.
