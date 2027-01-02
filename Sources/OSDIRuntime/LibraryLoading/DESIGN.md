# Library Loading

## Purpose and Scope

Parent: [OSDIRuntime](../DESIGN.md). No children. Own host acquisition and shared
library/lease lifecycle, including typed cleanup ownership.

## Responsibilities and Boundaries

Consume existing ArtifactAccessing sessions, materialize exact bytes privately,
verify identity, then call COSDI. Preserve source/read/native/cleanup failures.
No model initialization/evaluation, compiler process or matrix binding.

## Related Designs

| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [COSDI](../../COSDI/DESIGN.md) | depends on | open/inspect/close | Actual upstream ABI | C close failures keep a retryable owner |
| [StableStorage](../StableStorage/DESIGN.md) | used by | Noncopyable storage lease | Prevents unload while storage exists | Client callbacks run without Mutex |
| [Foundation](../../../../CircuiteFoundation/DESIGN.md) | depends on | Source session and exact reference | Identity/availability separation | Final source receipt and close both required |

## Architecture

```text
source open -> bounded pages to private file -> successful termination
  -> private-file SHA256/size check -> COSDI open/inspect -> shared owner
shared owner Mutex -> open/closing/closed/close-failed + lease count
```

### Kept copies

`OSDIStagedCopyRetention` selects the file lifetime. The default `.untilClose`
removes the private image on unload. A `.kept` load uses a protected file named
`osdi-sha256-<digest>.osdi` in the caller's trusted directory. See
[admission on reuse](#admission-on-reuse) for publication and verification.

| Property | Contract |
|---|---|
| Source | Read and verified completely at each load, also if a kept file exists |
| Publication | Exclusive rename or atomic link refuses an existing name |
| Admission | Every native open uses the independently verified private inode or a fully checked winner |
| Refusal | `OSDIKeptCopyError` in `OSDIError.host`, with the path and the reason. The loader never repairs, replaces or bypasses a refused file |
| Close | Unloads the image and leaves the file. The application controls removal after all users close |
| Same process | Libraries with one kept file share one native image. The dynamic loader counts the opens, and model and instance storage stay separate. The image has one limit table, so every load must choose the same `limitFunctions`; another choice fails and changes nothing |
| Parent directory | The caller selects a directory that other users cannot change, as for private staging |

## Contracts and Invariants

The source's observed artifact ID, total materialized bytes and private-file ID must
match the requested ID. No native constructor runs before these checks. Private files
are read-only and retained at least until unload; loading a trusted image does not qualify
unobserved native dependencies. Native-image pointer values stay inside the owner.
No global registry or environment variables hold a library/model.

`limitFunctions` is empty by default, and the library then refuses limiting.
`OSDILimitFunction.spice3()` returns the SPICE3F5 functions as an explicit choice. A function
runs inside native evaluation, possibly on several threads, so it must be thread-safe and
must live as long as the process.

The owner copies the parameter metadata of a descriptor at the first preparation and
shares these immutable values with later preparations. It records the longest text, so
a smaller caller limit still refuses. The native reads run outside Mutex; if two
preparations copy at the same time, the first stored value stays.

## State, Ownership, and Lifecycle

State transitions are serialized; C loader calls occur after admission and outside
Mutex. While closing, new storage leases refuse. In-use close is a failure with no
state change. On close failure, metadata values remain historical but native access
is quarantined; retry close is allowed. A failed open whose unload fails yields an
explicit pending-cleanup owner. Automatic destruction is a last-resort release;
explicit close carries fallible cleanup to the caller. A public library close that
fails native unload or private-file removal returns `cleanupRequired`, retaining a
cleanup-only delegate to the same shared library owner. Stack unwinding therefore
cannot destroy that owner before the caller observes the typed cause and chooses a
retry. The delegate owns no duplicate native handle and calls the internal close
operation directly. Every public pending-cleanup retry also retains that same
pending owner in `cleanupRequired` when native or filesystem cleanup fails, so
propagating a retry failure across another helper boundary preserves custody.
Automatic destruction invokes a private raw cleanup operation that cannot create a
self-retaining error. An intentional in-use refusal preserves its existing error
and owner state.

Native owner construction and publication accept a `sending OpaquePointer`: callers
relinquish the disconnected native-handle region on entry, including publication
failure. The initializer transfers that region into the sole Mutex-owned State.
No caller may retain an independently usable native handle after transfer; immutable
metadata contains only copied values. Storage and prepared models hold the same kind
of counted lease, and any number can coexist. The image closes only without leases. Internal synchronous handle borrowing
requires a live lease and runs its foreign-operation body after releasing Mutex.
`OSDIStorageLease` remains internal and noncopyable; `@usableFromInline` exports
its nominal type metadata because the public noncopyable model contains the lease in
its private layout. Optimized importing consumers may emit a symbolic reference
to that nominal descriptor. Metadata availability is an ABI obligation, not public
lease construction, state access or a second image authority. Stored ownership,
lease admission/release and Mutex isolation are unchanged.

Session destruction precedes lease release. This is an ownership boundary, not unchecked
Sendable conformance or a target-specific synchronization exception.

## Failure, Concurrency, and Constraints

Budgets are caller owned. Reads are asynchronous; native loading and memory state
operations are synchronous. Cancellation is checked between bounded pages and
before native loading. In-process dlopen cannot be force-cancelled. A trusted
conforming image is required; arbitrary forged pointers are not safe in-process.

## Independent staged image verification

Create a single private directory under the selected parent with one exclusive
`mkdir` requesting owner-only access. Retain the existing host failure and
operation name, and remove only directories that this call created. Check the
directory's permissions during a live load and its removal on close.

Complete the original bounded reader, terminal receipt, close and protection.
Then open one private read-only descriptor without following links. Check
regular file, size, owner and protection. Match device, inode, modification
time, size and protection across the descriptor and the final path. The
caller still controls the parent directory.

The existing Foundation SHA-256 session receives one initialized byte array
of at most 1 MiB, borrowed only after each chunk is complete. Lend the unread
suffix to POSIX read, retry EINTR, accumulate short reads, reject early EOF and
poll cancellation between chunks. Compare the digest and byte count, close
once and preserve both errors on joint failure. No buffer or descriptor crosses
a task boundary. Only a successful verification and close authorize native open.

## Verification and Change Impact

Test tampered bytes/size, source/read/close failure, native descriptor refusal,
same-content independent images, kept-file reuse and each refusal, active-lease close refusal and source/owner release.
Concurrency tests exercise metadata/lease/close access on the same owner. Future
foreign evaluation must retain a lease and avoid executing callbacks under Mutex.

Release compatibility verifies an actual external consumer link and model execution,
including its reference to `OSDIStorageLease` metadata; target compilation alone
cannot establish that the descriptor is exported.

## Admission on reuse

    absent -> exclusive private staging -> protect, hash, close -> publish once
                existing winner -> admit winner independently
    present -> bounded source read + receipt + close  ─┐
            -> independently hash protected file      ├─ join -> recheck name -> COSDI
               and close its descriptor              ─┘

The miss keeps the existing byte contract. On macOS use exclusive rename to
publish the verified inode without a transient second name on supporting
volumes. The existing atomic link algorithm remains the publication mechanism
on volumes without exclusive rename. A collision never replaces the existing
file. Only the owner removes its private staging directory. Failure may leave
a fully verified byte image. A later loader always applies fresh native checks.

A hit starts one structured child for the existing verifier. Only an immutable
generation observation crosses the join. No buffers, descriptor, native handle
or source lease escape a verifier. The existing 1 MiB maximum verifier buffer
can now coexist with the source page and the source's own digest buffer.
Source failure takes precedence as in the sequential implementation. Join
the child even on cancellation. Check the name again after source termination
against device, inode, owner, mode, size, modification and change timestamps.
Any change invalidates that observation. Overlapping link publication can change
the link count. A multiply linked observation requires fresh final validation
when its generation changes. Never infer a digest from a stat result.
The trusted directory and native model assumptions remain in force.

| State | Lifetime and synchronization | Failure |
|---|---|---|
| Candidate | one loader until publication or removal | preserve copy, publication and cleanup errors |
| Kept file | one protected file per digest, filesystem arbitration | no overwrite, repair or deletion of refused content |
| Verification | task-local hash and generation per acquisition | source failure, file failure, changed name or cancellation prevents native open |
| Library and models | existing owner Mutex and counted leases | existing close, retry, conflicting limit binding and isolation rules |
