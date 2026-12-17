"""Compare real point and range worker processes on arbitrary phi order."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import random
import struct
import time

from verify_range import RangeWorker
from verify_worker import Control, Worker, NONE, blob, phi_program


def fixture(destinations, variant="ordered", predecessors=2):
    if destinations < 3 or not 2 <= predecessors <= 65533:
        raise ValueError("Fixture dimensions")
    original = phi_program()
    sections = []
    for j in range(11):
        pos, count, width = struct.unpack_from("<QII", original, 72 + j * 16)
        sections.append((width, bytearray(original[pos:pos + count * width])))
    sections[0][1].extend(struct.pack("<II", 2, 0) * (destinations - 3))
    blocks, edges = sections[4][1], sections[6][1]
    for index in range(14, destinations + 11):
        edges.extend(struct.pack("<IIIIIIII", index, 2, 0, 0, index, 3, 1, 0))
    if predecessors > 2:
        # Additional static predecessors are never visited by the swap loop.
        struct.pack_into("<I", sections[3][1], 2 * 24 + 12, predecessors + 1)
        node = struct.pack("<IIIIIIIIII", 2, 7, 0, 0, 0, 1, NONE, 3, NONE, 0)
        blocks.extend(node * (predecessors - 2))
        extra = bytearray(16 * destinations)
        for i in range(destinations):
            struct.pack_into("<IIII", extra, i * 16, i + (4 if i < 3 else 11), 0, 0, 0)
        for block in range(5, predecessors + 3):
            extra[4::16] = bytes([block & 255]) * destinations
            extra[5::16] = bytes([block >> 8]) * destinations
            edges.extend(extra)
    if variant == "shuffled":
        records = list(struct.iter_unpack("<IIII", edges))
        random.Random(1729).shuffle(records)
        edges[:] = b"".join(struct.pack("<IIII", *row) for row in records)
    elif variant == "duplicate":
        edges[-16:] = edges[:16]
    elif variant == "missing":
        del edges[-16:]
    elif variant == "wrong-owner":
        struct.pack_into("<I", edges, 0, 9)
    elif variant == "bad-predecessor":
        struct.pack_into("<I", edges, 4, NONE)
    elif variant == "cross-block":
        struct.pack_into("<II", blocks, 4 * 40 + 12, 0, 1)
    elif variant != "ordered":
        raise ValueError(variant)
    struct.pack_into("<I", blocks, 3 * 40 + 16, len(edges) // 16)
    tape, descriptors = blob(248, sections)
    tape[:72] = original[:72]
    struct.pack_into("<Q", tape, 16, len(tape))
    for i, fields in enumerate(descriptors):
        struct.pack_into("<QII", tape, 72 + 16 * i, *fields)
    return bytes(tape)


def run(path, kind, tape, *, arena=64 << 20, work=10_000_000, requests=1):
    begin = time.monotonic()
    worker = kind(path, tape, arena=arena, work=work, precision=192)
    replies = []
    try:
        start = worker.start()
        ready = time.monotonic()
        if start == 0:
            for _ in range(requests):
                value = worker.evaluate() if kind == Worker else worker.box([0.0], [1.0])
                replies.append((value, worker.control.work, worker.control.detail, worker.control.usedBits))
                if len(replies) == 1:
                    first = time.monotonic()
                if not isinstance(value, list):
                    break
        end = time.monotonic()
    finally:
        exit_code = worker.close()
    times = dict(launch=ready - begin, total=time.monotonic() - begin)
    if replies:
        times.update(first=first - ready, steady=end - first)
    return (start, exit_code, replies), times


def minimum(path, kind, tape):
    low, high = 0, 1 << 23
    while high - low > 1:
        mid = (low + high) // 2
        outcome, _ = run(path, kind, tape, arena=mid, requests=0)
        if outcome[:2] == (0, 0):
            high = mid
        else:
            assert outcome[:2] == (None, 80), outcome
            low = mid
    return high


def compare(before, after):
    assert fixture(3) == phi_program()
    for kind in (Worker, RangeWorker):
        expected = [21., 0., 0., 0., 0., 0., 0., 0.] if kind == Worker else [[21.], [21.]] + [[0.]] * 6
        checks = 0
        for count in (16, 17, 517):
            for variant in ("ordered", "shuffled", "duplicate", "missing", "wrong-owner",
                            "bad-predecessor", "cross-block"):
                tape = fixture(count, variant)
                # Invalid programs close the child after the failure reply.
                left, _ = run(before, kind, tape, requests=2)
                right, _ = run(after, kind, tape, requests=2)
                assert left == right, (variant, left, right)
                start, code, replies = right
                assert code == 0
                if variant in ("ordered", "shuffled"):
                    assert start == 0 and len(replies) == 2 and all(v == expected for v, *_ in replies)
                elif variant == "missing":
                    assert start == 0 and len(replies) == 1 and replies[0][0] == 2, replies
                else:
                    assert start == 2 and not replies
                checks += 1
        tape = fixture(517, "shuffled")
        size = minimum(before, kind, tape)
        for binary in (before, after):
            assert run(binary, kind, tape, arena=size - 1, requests=0)[0][:2] == (None, 80)
            assert run(binary, kind, tape, arena=size, requests=0)[0][:2] == (0, 0)
            # Owners fit. The temporary key arrays and later stage cannot fit.
            assert run(binary, kind, fixture(517, "duplicate"), arena=8192)[0][:2] == (2, 0)
            assert run(binary, kind, tape, arena=8192)[0][:2] == (None, 80)
        limit = run(before, kind, tape)[0][2][0][1]
        for work in (limit - 1, limit):
            left = run(before, kind, tape, work=work)[0]
            right = run(after, kind, tape, work=work)[0]
            assert left == right and right[:2] == (0, 0)
            assert right[2][0][0] == (expected if work == limit else 7)
        print(json.dumps(dict(mode=kind.__name__, matched=checks, minimumReadyBytes=size,
                              exactWork=limit)), flush=True)


def benchmark(before, after, n):
    tape = fixture(n, "shuffled")
    runs = []
    for name, path in (("before", before), ("after", after), ("after", after), ("before", before)):
        result, times = run(path, Worker, tape, requests=3)
        runs.append((name, times, result))
    assert all(result == runs[0][2] for _, _, result in runs)
    status, code, replies = runs[0][2]
    assert status == code == 0 and len(replies) == 3 and all(v[0][0] == 21 for v in replies)
    print(json.dumps(dict(edges=2*n, requests=3, program=hashlib.sha256(tape).hexdigest(),
                          runs=runs)), flush=True)


def scale(path):
    # Synthetic block, only two predecessors are dynamically reached. These
    # are test budgets, not production defaults or original model estimates.
    for count, preds, variant in ((24576, 2, "shuffled"), (2294, 2676, "ordered")):
        tape = fixture(count, variant, preds)
        for kind in (Worker, RangeWorker):
            expected = [21.] + [0.] * 7 if kind == Worker else [[21.], [21.]] + [[0.]] * 6
            arena = (1200 if preds > 2 else 64) << 20
            total = 60_000_000 if preds > 2 else 10_000_000
            result, times = run(path, kind, tape, arena=arena, work=total, requests=3)
            status, code, replies = result
            assert status == code == 0 and len(replies) == 3
            assert all(row == replies[0] and row[0] == expected for row in replies)
            if kind == RangeWorker and preds > 2:
                limit = replies[0][1]
                short = run(path, kind, tape, arena=arena, work=limit - 1)[0]
                exact = run(path, kind, tape, arena=arena, work=limit)[0]
                assert short[:2] == (0, 0) and short[2][0][0] == 7
                assert exact == (0, 0, [replies[0]])
            print(json.dumps(dict(mode=kind.__name__, edges=count * preds, arena=arena,
                                  workLimit=total, result=result, seconds=times,
                                  program=hashlib.sha256(tape).hexdigest())), flush=True)


def model_trial(path, kind, program, setup, request):
    # Use the same captured singleton for both point lanes and box endpoints.
    # The test harness admits a 128-bit minimum before spawn. Never rewrite
    # any immutable control fields after the child has been admitted.
    control = Control.from_buffer_copy(request)
    n = control.active
    assert control.raw >= n > 0 and len(request) == 464 + 32 * n
    assert control.bits == 256 and control.minBits <= 128 <= control.maxBits
    assert request[64:96] == hashlib.sha256(program).digest()
    assert request[464:464 + 16*n] == request[464 + 16*n:]
    planes = [struct.unpack_from("<" + "d" * n, request, 464 + j*8*n) for j in range(4)]
    worker = kind(path, program, arena=control.arena, work=control.maxWork,
                  setup_bytes=setup, precision=control.bits)
    replies = []
    try:
        assert worker.start() == 0 and worker.raw == control.raw and worker.active == n
        worker.control.candidate = control.candidate
        worker.control.reference = control.reference
        for _ in range(2):
            result = worker.evaluate_vectors(planes)
            assert isinstance(result, list) and len(result) == 8
            vectors = 6 if kind == Worker else 4
            for j, lane in enumerate(result):
                assert len(lane) == (control.raw if j < vectors else control.raw ** 2)
            values = [v for lane in result for v in lane]
            assert all(map(math.isfinite, values)) and any(values)
            bits = struct.pack("<" + "d"*len(values), *values)
            c = Control.from_buffer_copy(worker.control)
            replies.append((bits, c.work, c.detail, c.usedBits, c.status, c.flags, c.hasBound,
                            struct.pack("<d", c.bound)))
    finally:
        exit_code = worker.close()
    assert exit_code == 0 and replies[0] == replies[1]
    return replies[0]


def models(before, after, receipt):
    cases = json.loads(receipt.read_bytes())["actualCases"]
    assert len(cases) == 4 and {c["id"] for c in cases} == {"bulk", "cmg", "img", "soi"}
    for case in cases:
        assert case["result"]["status"] == 0
        data = []
        for pin in case["inputs"]:
            content = Path(pin["path"]).read_bytes()
            assert hashlib.sha256(content).hexdigest() == pin["sha256"]
            data.append(content)
        assert data[2][:464].hex() == case["originalCapture"]["controlHex"]
        for kind in (Worker, RangeWorker):
            old = model_trial(before, kind, *data)
            new = model_trial(after, kind, *data)
            assert old == new, (case["id"], kind.__name__)
            print(json.dumps(dict(model=case["id"], mode=kind.__name__, work=new[1],
                                  scalars=len(new[0]) // 8, precision=new[3],
                                  output=hashlib.sha256(new[0]).hexdigest())), flush=True)


def main():
    if not __debug__:
        raise RuntimeError("Verification requires assertions")
    parser = argparse.ArgumentParser()
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--benchmark", type=int)
    group.add_argument("--scale", action="store_true")
    group.add_argument("--models", type=Path, help="Trusted constitutive identity receipt")
    args = parser.parse_args()
    if args.models:
        models(args.baseline, args.candidate, args.models)
    elif args.scale:
        scale(args.candidate)
    elif args.benchmark:
        benchmark(args.baseline, args.candidate, args.benchmark)
    else:
        compare(args.baseline, args.candidate)


if __name__ == "__main__":
    main()
