"""Scalar checks of the arithmetic in the actual emitted GPU round loops."""

from pathlib import Path
from tempfile import TemporaryDirectory
import re
import struct
import unittest

import generate
from vectors import VECTORS


def simulate(source, block, ptx):
    """Model one active thread, from input registers to output registers."""
    bits = len(block) * 8
    table = source.split(".visible .entry" if ptx else ".text", 1)[0]
    data = [int(word, 16) for word in re.findall(r"0x[0-9a-f]{8}", table)]
    if len(data) != len(generate.DATA):
        raise ValueError("unexpected table size")
    label = ("" if ptx else ".L") + f"areion{bits}_round"
    branch = "@%p bra " if ptx else "s_cbranch_scc1 "
    body = source.split(label + ":")[1].split(branch + label)[0].strip()
    ops = [re.split(r",?\s+", line.strip().rstrip(";")) for line in body.splitlines()]

    fmt = f"<{bits // 32}I"
    words = [("%r" if ptx else "v") + str(i) for i in range(bits // 32)]
    r = dict(zip(words, struct.unpack(fmt, block)))
    r.update({"%round": 0, "%table": 0, "%key": 1024, "s[8:9]": 0, "s10": 1024})

    if not ptx:
        prologue = source.split(f"areion{bits}:")[1].split(label + ":")[0]
        for reg, mask in re.findall(r"s_mov_b32 (s[23]), (0x[0-9a-f]+)", prologue):
            r[reg] = int(mask, 16)

    def load(offset):
        if offset % 4 or offset < 0:
            raise ValueError(offset)
        return data[offset // 4]

    # Make AMD load results unavailable until their matching wait. This checks
    # dependencies in the emitted loop without assuming any instruction latency.
    pending = {"vmcnt(0)": {}, "lgkmcnt(0)": {}}
    for _ in range(16):
        repeat = None
        for op, dst, *args in ops:
            if any(reg in queue for queue in pending.values() for reg in (dst, *args)):
                raise ValueError(f"register used before wait in {op} {dst} {args}")
            if op == "s_waitcnt":
                r.update(pending[dst])
                pending[dst].clear()
                continue
            if op == "s_load_dwordx4":
                base = r[args[0]] + r[args[1]]
                first = int(dst[2:].split(":")[0])
                for i in range(4):
                    pending["lgkmcnt(0)"][f"s{first+i}"] = load(base + 4*i)
                continue
            if op == "ld.const.u32":
                base, _, offset = args[0][1:-1].partition("+")
                r[dst] = load(r[base] + int(offset or 0))
                continue
            if op == "v_lshlrev_b32_sdwa":
                shift, src, pad, select = args
                if pad != "dst_unused:UNUSED_PAD" or select not in (
                        "src1_sel:BYTE_0", "src1_sel:BYTE_1", "src1_sel:BYTE_2", "src1_sel:BYTE_3"):
                    raise ValueError(args)
                byte = (r[src] >> (8 * int(select[-1]))) & 255
                r[dst] = (byte << int(shift)) & 0xFFFFFFFF
                continue
            values = [int(a, 0) if a.isdigit() or a.startswith("0x") else r[a] for a in args]
            x = values[0]
            if op in ("v_bfe_u32", "bfe.u32"):
                value = (x >> values[1]) & ((1 << values[2]) - 1)
            elif op in ("v_perm_b32", "prmt.b32"):
                # AMD numbers bytes from the second operand, PTX from the first.
                if op == "v_perm_b32":
                    pair, width = (x << 32) | values[1], 8
                else:
                    pair, width = (values[1] << 32) | x, 4
                value = 0
                for i in range(4):
                    index = (values[2] >> (width * i)) & ((1 << width) - 1)
                    if index > 7:
                        raise ValueError("unsupported byte selector")
                    value |= ((pair >> (8 * index)) & 255) << (8 * i)
            elif op == "lop3.b32":
                value = 0
                for bit in range(32):
                    index = sum(((v >> bit) & 1) << (2 - i) for i, v in enumerate(values[:3]))
                    value |= ((values[3] >> index) & 1) << bit
            elif op == "global_load_dword":
                pending["vmcnt(0)"][dst] = load(x + values[1])
                continue
            elif op == "mad.wide.u32":
                value = x * values[1] + values[2]
            elif op in ("s_add_u32", "add.u64", "add.u32"):
                value = x + values[1]
            elif op in ("v_xor_b32", "xor.b32"):
                value = x ^ values[1]
            elif op == "v_alignbit_b32":
                value = ((x << 32) | values[1]) >> values[2]
            elif op == "shf.l.wrap.b32":
                value = ((values[1] << 32) | x) >> (32 - values[2])
            elif op == "s_cmp_lt_u32":
                repeat = r[dst] < x
                continue
            elif op == "setp.lt.u32":
                repeat = x < values[1]
                continue
            else:
                raise ValueError(op)
            r[dst] = value & 0xFFFFFFFF
        if repeat is False:
            return struct.pack(fmt, *(r[k] for k in words))
    raise ValueError("round loop failed to terminate")


class KernelTest(unittest.TestCase):
    def test_vectors(self):
        with TemporaryDirectory() as directory:
            outdir = Path(directory)
            generate.generate(outdir)
            for target in generate.AMD_TARGETS:
                with self.subTest(target=target):
                    source = (outdir / f"areion-{target}.s").read_text()
                    triple = f"amdgcn-amd-amdhsa-unknown-{target}"
                    self.assertIn(f'.amdgcn_target "{triple}"', source)
                    self.assertIn(f"amdhsa.target: {triple}", source)
                    self.assertEqual(source.count(".amdhsa_reserve_flat_scratch"),
                                     2 if target == "gfx90a" else 0)
                    self.check_vectors(source, False)
            with self.subTest(target="ptx"):
                self.check_vectors((outdir / "areion.ptx").read_text(), True)

    def check_vectors(self, source, ptx):
        for bits, outputs in VECTORS.items():
            size = bits // 8
            inputs = (bytes(size), bytes(range(size)))
            for index, (block, expected) in enumerate(zip(inputs, outputs)):
                with self.subTest(bits=bits, index=index):
                    result = simulate(source, block, ptx)
                    self.assertEqual(result.hex(), expected)


if __name__ == "__main__":
    unittest.main()
