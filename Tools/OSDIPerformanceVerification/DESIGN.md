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

## Paired preparation measurement

Use the same probe source with both SDK revisions. One process measures one model,
starting before artifact referencing and loading. Record first makeModel, first
evaluation, the end-to-end interval through that result and close separately.
Then measure repeated preparations on that library with identical options and
no cross-instance history reuse. Count allocations outside timing. Alternate
baseline and candidate order over multiple process pairs. Report medians, spread,
and load. A new process does not imply an empty filesystem cache. Keep correctness
checks and the separate direct-ABI timing outside the preparation measurements.

For first-result attribution, split source referencing from the loader, which
includes opening the source, staging, verification, native open and source close.
The comparison always uses the default private copy. As a separate diagnostic,
run the same candidate once with a new kept copy and again with that verified
copy in a fresh process. Only the latter can reuse the image. Keep it out of the
baseline comparison and never substitute a kept load for the first private load.

### Reproduction

Build the probe in Release against each SDK. For a revision predating the
measurement, copy only the two Swift files in the PerformanceProbe target into
an isolated checkout of that revision. Use the same DirectABI source, package
lock, compiler and input manifest. Run the comparison from this directory.

    python3 compare_preparation.py --manifest "$MANIFEST" --baseline "$BASE" \
        --candidate "$CANDIDATE" --pairs 32 --output "$FRESH_DIRECTORY"

The JSON result includes the individual process data, command receipts, identities
and interquartile ranges. The allocation counter runs on an additional preparation
after timing. The separate loading diagnostic takes an explicit private directory.
Use a new one for each experiment, then reuse that same directory across processes.

    "$CANDIDATE" --preparation-kept "$IMAGE" "$PRIVATE_DIRECTORY"

### Local observations on 2026-12-30

The baseline was 3.0.0 (b42e3ee). Both builds used Swift 6.4.3 on Apple silicon.
The manifest SHA-256 was
827109a577891de395acbe1fd96c9d46e4cc69a5594f352d7fe11f21ac77b02c.
The final comparison used 32 alternating pairs of new processes per family.
Each process prepared one model with default parameters, evaluated a transient
point with explicit zero history and then timed 31 more preparations. The table
shows medians, with the baseline first. The last column counts allocations for
one additional preparation. The first result includes input referencing,
verified loading, options, preparation and evaluation. It excludes process
startup, model compilation and close.

| Family | Resolved values | First preparation (µs) | Repeated preparation (µs) | First result (ms) | Allocations |
|---|---:|---:|---:|---:|---:|
| BULK | 1179 | 917.8 → 871.4 | 157.9 → 93.5 | 39.32 → 37.99 | 49 → 32 |
| CMG | 1972 | 1634.4 → 1416.3 | 259.3 → 152.3 | 44.75 → 42.55 | 51 → 32 |
| IMG | 876 | 736.2 → 664.5 | 114.8 → 71.9 | 38.27 → 38.68 | 56 → 39 |
| SOI 101 | 1504 | 1215.9 → 1205.9 | 200.9 → 117.0 | 138.41 → 133.11 | 55 → 36 |

| Family | Candidate reference + load (ms) | First evaluation (µs) | Model close (µs) | Repeated preparation IQR (µs) | First result IQR (ms) |
|---|---:|---:|---:|---:|---:|
| BULK | 36.57 | 155.9 | 2.31 | 92.5–107.2 | 36.45–43.72 |
| CMG | 40.86 | 202.5 | 2.77 | 149.2–162.6 | 39.13–46.11 |
| IMG | 37.84 | 145.1 | 2.63 | 67.5–79.6 | 35.56–50.53 |
| SOI 101 | 131.74 | 235.1 | 3.00 | 114.8–124.3 | 128.13–143.32 |

Every paired repeated-preparation median improved. First-preparation wins were
19, 24, 22 and 20 of 32 respectively. First-result wins were 18, 20, 14 and 22.
The host was busy (one-minute load average 56.3 to 48.1). In an earlier 24-pair
instrumentation run the first-result medians increased on all four families.
The full first-result improvement is inconclusive. With the existing optional
kept copy, eight subsequent new processes reached the first result in medians
of 4.34, 4.86, 4.06 and 16.01 ms. These observations exclude the initial
publication of the kept copy and do not change the default retention policy.

Outside timing, the independent native observer read the complete numeric
parameter sequence immediately after setup. Across 36 cases and 216 contexts,
294,048 resolved entries matched in order and all 216 CLI reports matched the
3.0.0 reports byte for byte. The capability checks covered another 123 points.
These checks concern the exact artifacts and sampled contexts. They confer no
authority over circuit history, physical qualification or release.

The independent steady-state check observed zero allocations during every
1,000-evaluation interval. On the final probe the five-process medians added
105.8, 95.5, 84.1 and 86.5 ns respectively. BULK missed the 100 ns limit.
The same SDK before the probe split the loading interval measured 69.0,
77.1, 53.9 and 70.2 ns. A separate five-pair check on the busy host also
missed the limit with unmodified 3.0.0 on three families. Its IMG differences
between the SDK and direct ABI ranged from −2,119 to +1,834 ns across both
revisions. Keep the failed check and the original limit. These measurements
cannot establish a steady-state regression or qualify a release.

### Private image and point evaluation follow-up

The comparison used the same Release probe from 52d0d7d on 3.0.0 and the
3.0.1 candidate. Each experiment used 32 alternating pairs of new processes
per model, each with a new private file. The first two columns are from the
unmodified probe. A second build recorded uptime immediately before staging,
before entering COSDI and after its return, with output after the last clock
read. Staging includes source admission, every page, private creation, source
close and independent file verification. The last column counts pairs in which
staging took less time. All times are medians with 3.0.0 first.

| Family | Reference and load (ms) | Repeated preparation (µs) | Staging (ms) | Staging wins |
|---|---:|---:|---:|---:|
| BULK | 28.95 → 29.13 | 99.4 → 60.2 | 1.860 → 1.553 | 26/32 |
| CMG | 34.40 → 38.55 | 167.2 → 98.5 | 2.510 → 2.052 | 28/32 |
| IMG | 30.18 → 28.72 | 74.2 → 44.1 | 1.607 → 1.388 | 27/32 |
| SOI 101 | 103.04 → 100.67 | 128.6 → 74.4 | 20.588 → 15.573 | 25/32 |

The instrumented load including referencing fell 0.7%, 4.6%, 3.4% and 6.2%.
The two series disagree on the direction for BULK and CMG. Native open and
inspection dominated both small and large models. The measurements support a
reduction in SDK staging work. They do not demonstrate a consistent end-to-end
latency reduction. The earlier comparison against 52d0d7d also missed its strict
repeated preparation improvement check on SOI (72.90 → 72.96 µs).

With `OSDI_VERIFIER_IMAGES` set to the four-library directory, the Release test
`compareStagedVerificationOnModelCopies` alternates the former file referencer
and the new verifier on the same protected copies. All 32 pairs per family
improved. Median verification fell 42.6%, 34.5%, 42.1% and 17.4%. This isolates
verification from source access and native loading.

The first two independent five-process runs of the new Jacobian check added
62.8/67.4/42.7/55.0 ns and 94.7/84.5/50.4/66.4 ns in table order. The original
52d0d7d probe added 107.6/115.4/97.8/93.7 ns. An intermediate Swift temporary
buffer allocated once per evaluation and was discarded. Both accepted runs
passed the unchanged zero-allocation check. Only the exact commit's release
gate can supply release evidence.

## Identity of every sample

[QF-1](../../SPEC.md#qualification-and-first-native-inspection) uses the family
profile shared with the independent observer. Both probes select descriptor zero.
Return its actual index and name and the SHA-256 of the loaded library reference
outside timing. Check these for every sample against the selected profile and
manifest. Compare the files before and after the series. Use the same probe
sources on both revisions. Legacy reports without these fields cannot qualify.

## First private open on 2026-12-31

The reference is c7ae3c5. The candidate changes only the native header and
string checks in the SDK. Both used the updated Release probe on arm64 macOS
with Swift 6.4.3 and manifest SHA-256
`1e8cad79a452c2b14ddae772ed65299e71d0980774ed45a880dc2c17bae0b86d`.
Each series alternated 64 pairs per family, one process and one fresh private
copy per observation. All pairs include the first evaluation with explicit
zero history. OS caches may be warm. The independent checks ran separately.

Five uptime samples in temporary builds bracketed image inspection, dlopen,
symbol and table admission, and the descriptor loop ending before limit binding.
Inspection sums the three intervals outside dlopen for each process. The native
interval includes dlopen. A second series measured uninstrumented loads from
source referencing to the returned library. Times are medians, reference first.

| Family | Descriptors (µs) | Inspection (µs) | Faster inspections | Native interval (ms) | Load (ms) | Through first result (ms) |
|---|---:|---:|---:|---:|---:|---:|
| BULK | 45.71 → 38.77 | 119.04 → 110.15 | 52/64 | 21.06 → 20.77 | 26.02 → 25.42 | 26.62 → 26.03 |
| CMG | 60.54 → 49.15 | 142.79 → 130.44 | 55/64 | 23.11 → 22.75 | 29.15 → 30.53 | 30.24 → 31.47 |
| IMG | 19.15 → 14.19 | 98.90 → 93.40 | 49/64 | 25.00 → 25.63 | 30.90 → 31.24 | 31.39 → 31.73 |
| SOI 101 | 60.85 → 53.13 | 158.40 → 149.15 | 45/64 | 69.77 → 70.76 | 95.05 → 97.13 | 95.87 → 97.92 |

The median sum of the four inspection times fell 6.95%. The loader accounted
for over 99% of the native interval on each family. The summed uninstrumented
load improved in 32 of 64 pairs and its median rose 2.56%. These observations
support faster inspection only. A special case for empty strings was discarded
after a resident-image gain failed to carry over to first access.

| Family | First preparation (µs) | Repeated preparation (µs) | First model close (µs) | Median SDK evaluation overhead (ns) |
|---|---:|---:|---:|---:|
| BULK | 500.79 → 503.90 | 54.85 → 56.50 | 1.38 → 1.33 | 55.90 |
| CMG | 774.67 → 775.25 | 88.88 → 91.83 | 1.46 → 1.46 | 56.48 |
| IMG | 378.40 → 378.94 | 40.48 → 40.96 | 1.40 → 1.42 | 47.17 |
| SOI 101 | 647.38 → 644.90 | 68.31 → 70.48 | 1.62 → 1.58 | 52.08 |

Repeated preparation uses the median of 31 preparations per process. The
separate five-process comparison against direct ABI measured zero allocations
in every 1,000-evaluation sample. Repeated preparation was 1.2–3.3% slower
than c7ae3c5 in this series. Against 3.0.0, the 32-pair preparation comparison
retained an 8.1–9.7% reduction for the first preparation and 38.1–40.5% for
repeated preparations across the four families.

## First use and reuse protocol

For IMG-4 measure real Release commands, from process launch through report
write and exit. Use the same requests, native bytes, options and host and
alternate the order. Separate four serial private loads, serial first kept
loads, serial kept hits, concurrent first kept loads and concurrent kept hits.
Use fresh directories per pair and one process per independent model. Reuse
the same inode only on hits. Include every slow sample and record spread.
Time neither oracle comparison nor receipt validation inside a command group.
Also compare old and new SDK probes in separate processes on identical kept
files to isolate scheduling of the two checks. Filesystem caches may be warm.

Before adoption, compare actual command reports byte for byte, including the
first evaluation, and bind all families to exact images. Repeat the entire
ordinary matrix with the independent observer outside timing. Keep the default
private release gate independent. These tests cannot establish circuit coverage.

## Native image measurements

On Apple arm64 macOS 27.2.1, Swift 6.4.3 Release, the input manifest SHA-256
was `1e8cad79a452c2b14ddae772ed65299e71d0980774ed45a880dc2c17bae0b86d`.
This local experiment compares the verified image change with the existing
kept mode at `02dae75`. New means a new file and a new process. Source data
and OS caches can be warm. The first command creates its own image. No
preload, discarded first sample, or cached numerical output is involved.

### Attribution

A separate control timed only the first `dlopen(RTLD_NOW | RTLD_LOCAL)`
in a process, followed by symbol lookup and close outside the interval.
Each protected new copy or APFS clone was checked against its manifest
before starting the process. Other processes opened the same file before
and after a rename. Medians of ten trials per family in milliseconds follow.

| Family | New file | New clone | Same file | Renamed same file |
|---|---:|---:|---:|---:|
| BULK | 45.49 | 46.58 | 0.343 | 0.336 |
| CMG | 46.34 | 46.20 | 0.286 | 0.284 |
| IMG | 43.04 | 42.90 | 0.231 | 0.240 |
| SOI 101 | 69.12 | 69.14 | 0.310 | 0.303 |

The new files had zero median major faults and under one millisecond of
process CPU per open. Darwin sampling found 686 of 731 dlopen samples in
`mapSegments → fcntl → __fcntl` and four in `registerSignature`. The stack
identifies a wait location. It cannot identify the kernel policy responsible.
Copying fewer bytes to a new inode did little for this wait. Reopening a
protected inode in a separate process had the largest effect.

The sampled loader also held its process-wide write lock. Four simultaneous
first opens on threads of one process took 162–332 ms in four trials.
Preflight left the subsequent first load expensive. A separate five-pair
control including process launches reduced median elapsed time for four
new files from 219.64 to 98.27 ms with four independent processes. Thus the
caller can overlap independent requests without reordering a model history.

### Release SDK

Each pair uses a new directory per build and checks that a fresh second process
uses that build's original verified file. The builds receive identical model
bytes. Both runs alternate build order. All 64 pairs per model from two
32-pair runs are included. The one-minute host load averages started at
41.4 and 12.7 on 14 logical CPUs. Values are medians in milliseconds.
`verifiedLoadNS` starts after the probe computes the source reference and
ends at the returned library. The last two columns start before referencing
and include preparation and the first transient evaluation with zero history.

| Model | Verified new | Verified reuse | Reuse faster | Through first result, new | Through first result, reuse |
|---|---:|---:|---:|---:|---:|
| BULK | 42.490 → 39.796 | 1.620 → 1.234 | 62/64 | 45.920 → 44.230 | 5.290 → 4.923 |
| CMG | 52.577 → 50.948 | 2.021 → 1.442 | 61/64 | 57.777 → 55.467 | 6.105 → 5.458 |
| IMG | 47.783 → 45.610 | 1.398 → 1.088 | 59/64 | 51.626 → 49.774 | 4.832 → 4.640 |
| SOI 101 | 124.003 → 123.042 | 12.291 → 7.126 | 64/64 | 134.952 → 133.223 | 21.569 → 16.279 |

Verified new loads improved in 38, 38, 40 and 30 pairs respectively. For SOI,
the first run went from 127.137 to 131.356 ms and the second from 110.485
to 109.941 ms. A consistent single-file first-open improvement was not
established. The reuse improvement survived both load conditions.

### Four independent CLI evaluations

The same candidate binary ran all six conditions. Medians with interquartile
ranges in milliseconds include command launch, one full DC request per family,
all checks, report persistence, reload and exit. Each of 24 pairs compares
all six sets of four reports byte for byte with a fresh private run. The
private parallel control separates the scheduling gain from retained storage.

| Storage | Serial | Four processes |
|---|---:|---:|
| Private | 437.99 [426.05, 447.98] | 170.56 [162.43, 180.16] |
| First kept load | 428.20 [411.56, 440.67] | 164.41 [154.39, 174.57] |
| Kept reuse | 178.99 [173.85, 186.03] | 63.03 [58.97, 65.62] |

Run the following from the performance tool directory with two Release probes,
the candidate CLI and a gate directory containing the original DC requests.
The supplied inputs identify requests only. Recompute the independent
[evaluation checks](../OSDIEvaluationVerification/DESIGN.md#image-lifetime-checks)
outside these intervals. Python drives the comparison only.

```sh
for run in 1 2; do
  python3 compare_image_loading.py --manifest "$MANIFEST" --baseline "$OLD_PROBE" \
    --candidate "$PROBE" --pairs 32 --output "$RESULTS/sdk-$run" || exit 1
done
python3 compare_image_loading.py --manifest "$MANIFEST" --cli "$CLI" \
  --inputs "$INPUTS" --pairs 24 --output "$RESULTS/cli"
```

Pool the two SDK sample arrays by build, phase and family before computing
medians. Retain both per-run summaries. The CLI group totals measure wall
time, including contention. They cannot predict a circuit simulation time.
