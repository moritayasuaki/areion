#!/usr/bin/env python3
"""Optional Python caller using the system ctypes FFI."""
from ctypes import CDLL, addressof, c_size_t, c_void_p, create_string_buffer, string_at
from pathlib import Path
import sys
from time import perf_counter_ns

widths = {"256": 32, "512": 64, "256-inverse": 32, "512-inverse": 64}


def count(text, limit):
    if text.isascii() and text.isdecimal() and 1 <= int(text) <= limit:
        return int(text)
    sys.exit(f"expected a positive count up to {limit}")


if len(sys.argv) != 4 or sys.argv[1] not in widths:
    sys.exit("expected 256|512|256-inverse|512-inverse BATCH ROUNDS")
op = sys.argv[1]
batch = count(sys.argv[2], 4096)
rounds = count(sys.argv[3], 10_000_000)
size = batch * widths[op]
storage = create_string_buffer(size + 63)
offset = -addressof(storage) % 64
storage[offset:offset+size] = bytes((29 * i + 7 + i // 256) % 256 for i in range(size))
ptr = c_void_p(addressof(storage) + offset)
library = CDLL(str(Path(__file__).resolve().with_name("libareion_many.so")))
symbol = "areion" + op.replace("-", "_") + ("_many" if batch > 1 else "")
fn = getattr(library, symbol)
fn.restype = None
fn.argtypes = [c_void_p, c_void_p] + ([c_size_t] if batch > 1 else [])
args = (ptr, ptr) if batch == 1 else (ptr, ptr, c_size_t(batch))
start = perf_counter_ns()
for _ in range(rounds):
    fn(*args)
elapsed = perf_counter_ns() - start
print(rounds * batch, elapsed, string_at(ptr, size).hex())
