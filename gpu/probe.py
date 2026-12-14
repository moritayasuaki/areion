#!/usr/bin/env python3
"""Validate an Areion GPU module, then report states processed and elapsed ns."""

import ctypes as c
from ctypes.util import find_library
import math
import os
import sys
from contextlib import ExitStack
from pathlib import Path

from vectors import VECTORS


def run(backend, bits, stack):
    hip = backend == "amd"
    default = Path("build") / ("areion.hsaco" if hip else "areion.cubin")
    path = Path(os.getenv("AREION_GPU_MODULE", default))
    if not path.is_file():
        raise RuntimeError(f"missing {path} (see gpu/README.md)")
    if not sys.platform.startswith("linux") or c.sizeof(c.c_void_p) != 8:
        raise RuntimeError("the GPU probe requires 64-bit Linux")

    lib = c.CDLL((find_library("amdhip64") or "libamdhip64.so")
                 if hip else "libcuda.so.1")
    ptr, u32, size = c.c_void_p, c.c_uint32, c.c_size_t

    def bind(amd_name, nvidia_name, *types):
        name = amd_name if hip else nvidia_name
        fn = getattr(lib, name)
        fn.argtypes = types
        fn.restype = c.c_int

        def call(*args):
            status = fn(*args)
            if status:
                raise RuntimeError(f"{name} failed with driver status {status}")
        return call

    bind("hipInit", "cuInit", u32)(0)
    if hip:
        bind("hipSetDevice", None, c.c_int)(0)
    else:
        device, ctx = c.c_int(), ptr()
        bind(None, "cuDeviceGet", ptr, c.c_int)(c.byref(device), 0)
        bind(None, "cuDevicePrimaryCtxRetain", ptr, c.c_int)(c.byref(ctx), device)
        stack.callback(bind(None, "cuDevicePrimaryCtxRelease_v2", c.c_int), device)
        bind(None, "cuCtxSetCurrent", ptr)(ctx)

    module, kernel = ptr(), ptr()
    bind("hipModuleLoad", "cuModuleLoad", ptr, c.c_char_p)(c.byref(module), bytes(path))
    stack.callback(bind("hipModuleUnload", "cuModuleUnload", ptr), module)
    lookup = bind("hipModuleGetFunction", "cuModuleGetFunction", ptr, ptr, c.c_char_p)
    lookup(c.byref(kernel), module, f"areion{bits}".encode())
    allocate = bind("hipMalloc", "cuMemAlloc_v2", ptr, size)
    free = bind("hipFree", "cuMemFree_v2", ptr)
    upload = bind("hipMemcpyHtoD", "cuMemcpyHtoD_v2", ptr, ptr, size)
    download = bind("hipMemcpyDtoH", "cuMemcpyDtoH_v2", ptr, ptr, size)
    launch = bind("hipModuleLaunchKernel", "cuLaunchKernel", ptr, *([u32] * 7), ptr, ptr, ptr)
    source, dest = ptr(), ptr()
    width, batch, repeats = bits // 8, 1 << 18, 8
    for handle in (source, dest):
        allocate(c.byref(handle), batch * width)
        stack.callback(free, handle)

    def dispatch(n, output):
        count = u32(n)
        params = (ptr * 3)(c.addressof(output), c.addressof(source), c.addressof(count))
        launch(kernel, (n + 63) // 64, 1, 1, 64, 1, 1, 0, None, params, None)

    # Only the first lane of group two should write. Check in-place too.
    inputs = (bytes(width) + bytes(range(width))) * 64
    answers = bytes.fromhex("".join(VECTORS[bits])) * 64
    for target in (dest, source):
        sentinel = inputs if target is source else b"\xa5" * len(inputs)
        upload(source, inputs, len(inputs))
        if target is dest:
            upload(target, sentinel, len(sentinel))
        dispatch(65, target)
        observed = c.create_string_buffer(len(inputs))
        download(observed, target, len(inputs))
        end = 65 * width
        if observed.raw != answers[:end] + sentinel[end:]:
            raise RuntimeError(f"Areion-{bits} vector or tail guard failed")

    create = bind("hipEventCreateWithFlags", "cuEventCreate", ptr, u32)
    destroy = bind("hipEventDestroy", "cuEventDestroy_v2", ptr)
    record = bind("hipEventRecord", "cuEventRecord", ptr, ptr)
    wait = bind("hipEventSynchronize", "cuEventSynchronize", ptr)
    elapsed = bind("hipEventElapsedTime", "cuEventElapsedTime", ptr, ptr, ptr)
    start, stop, ms = ptr(), ptr(), c.c_float()
    for event in (start, stop):
        create(c.byref(event), 0)
        stack.callback(destroy, event)

    upload(source, os.urandom(batch * width), batch * width)
    dispatch(batch, dest)
    record(start, None)
    for _ in range(repeats):
        dispatch(batch, dest)
    record(stop, None)
    wait(stop)
    elapsed(c.byref(ms), start, stop)
    if not math.isfinite(ms.value) or ms.value <= 0:
        raise RuntimeError("invalid GPU event time")
    return batch * repeats, round(ms.value * 1_000_000)


if __name__ == "__main__":
    backend = os.getenv("AREION_GPU")
    if backend not in ("amd", "nvidia") or sys.argv[1:] not in (["256"], ["512"]):
        sys.exit("Usage: AREION_GPU=amd|nvidia gpu/probe.py 256|512")
    try:
        with ExitStack() as stack:
            result = run(backend, int(sys.argv[1]), stack)
        print(*result)
    except (OSError, AttributeError, RuntimeError) as e:
        sys.exit(f"{backend} probe failed: {e}")
