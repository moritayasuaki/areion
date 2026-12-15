"""Emit experimental AMDGCN and PTX forward kernels. See README.md for the ABI."""

from argparse import ArgumentParser
from contextlib import redirect_stdout
from pathlib import Path
import subprocess

# IACR ePrint 2023/794, Table 1. Low word first in each 16-byte AES state.
RC = (
    0x243F6A8885A308D313198A2E03707344,
    0xA4093822299F31D0082EFA98EC4E6C89,
    0x452821E638D01377BE5466CF34E90C6C,
    0xC0AC29B7C97C50DD3F84D5B5B5470917,
    0x9216D5D98979FB1BD1310BA698DFB5AC,
    0x2FFD72DBD01ADFB7B8E1AFED6A267E96,
    0xBA7C9045F12C7F9924A19947B3916CF7,
    0x801F2E2858EFC16636920D871574E690,
    0xA458FEA3F4933D7E0D95748F728EB658,
    0x718BCD5882154AEE7B54A41DC25A59B5,
    0x9C30D5392AF26013C5D1B023286085F0,
    0xCA417918B8DB38EF8E79DCB0603A180E,
    0x6C9E0E8BB01E8A3ED71577C1BD314B27,
    0x78AF2FDA55605C60E65525F3AA55AB94,
    0x5748986263E8144055CA396A2AAB10B6,
)
ROUNDS = {256: 10, 512: 15}
AMD_TARGETS = ("gfx90a", "gfx942")
NVIDIA_TARGETS = ("sm_80", "sm_86", "sm_87", "sm_89", "sm_90", "sm_100", "sm_120")


def xtime(x):
    return (x << 1) ^ (0x11B if x & 128 else 0)


def multiply(x, y):
    result = 0
    while y:
        if y & 1:
            result ^= x
        x, y = xtime(x), y >> 1
    return result


def t0(x):
    """FIPS 197 S-box followed by the first column of MixColumns."""
    y = 1
    for bit in bin(254)[2:]:
        y = multiply(y, y)
        if bit == '1':
            y = multiply(y, x)
    s = y ^ 0x63
    for k in range(1, 5):
        s ^= ((y << k) | (y >> (8 - k))) & 255
    return xtime(s) | (s << 8) | (s << 16) | ((s ^ xtime(s)) << 24)


DATA = [t0(i) for i in range(256)] + [
    (rc >> (32 * k)) & 0xFFFFFFFF for rc in RC for k in range(4)
]


def table_lines():
    return [", ".join(f"0x{x:08x}" for x in DATA[i:i+4]) for i in range(0, len(DATA), 4)]


# Issue all 16 T0 lookups for ShiftRows before consuming any of them. This
# frees the input registers for the result and needs just one AMD wait per AES.
# Registers 40 and 41 are scratch. The output pointer starts at v42.
def lookup(src, table):
    for col in range(4):
        for row in range(4):
            yield "lookup", table + 4 * col + row, src + (col + row) % 4, row
    yield "wait", 0, 0, 0


def mix(table, dst, key=None):
    for i in range(4):
        yield "mix", dst + i, table + 4 * i, None if key is None else key + i


def last(table, dst):
    # Each T0 entry contains the unmixed S-box byte at bits 8..15.
    for i in range(4):
        yield "last", dst + i, table + 4 * i, None


def round_ops(bits):
    if bits == 256:
        # (a,b) -> (AES(AES(a) ^ RC) ^ b, Last(a))
        # Retain the first 16 lookups until b has been consumed.
        yield from lookup(0, 8)
        yield from mix(8, 0)
        for i in range(4):
            yield "rc", i, i, None
        yield from lookup(0, 24)
        yield from mix(24, 0, 4)
        yield from last(8, 4)
    else:
        # (a,b,c,d) -> (AES(a) ^ b, AES(Last(c) ^ RC), AES(c) ^ d, Last(a))
        # Consume d before writing Last(a), then consume b before writing
        # the final AES result. Only Last(c) needs a separate state (16..19).
        yield from lookup(8, 20)
        yield from mix(20, 8, 12)
        yield from last(20, 16)
        for i in range(4):
            yield "rc", 16 + i, i, None
        yield from lookup(0, 20)
        yield from mix(20, 0, 4)
        yield from last(20, 12)
        yield from lookup(16, 20)
        yield from mix(20, 4)


def ptx_op(op, dst, src, arg):
    d, s = f"%r{dst}", f"%r{src}"
    if op == "lookup":
        yield f"bfe.u32 {d}, {s}, {8 * arg}, 8;"
        yield f"mad.wide.u32 %addr, {d}, 4, %table;"
        yield f"ld.const.u32 {d}, [%addr];"
    elif op == "last":
        # Select byte 1 from each adjacent pair, then combine low halves.
        yield f"prmt.b32 %r40, {s}, %r{src+1}, 0x0051;"
        yield f"prmt.b32 %r41, %r{src+2}, %r{src+3}, 0x0051;"
        yield f"prmt.b32 {d}, %r40, %r41, 0x5410;"
    elif op == "mix":
        # 0x96 is the three-input XOR truth table.
        yield f"shf.l.wrap.b32 %r40, %r{src+1}, %r{src+1}, 8;"
        yield f"shf.l.wrap.b32 %r41, %r{src+2}, %r{src+2}, 16;"
        yield f"lop3.b32 {d}, {s}, %r40, %r41, 0x96;"
        yield f"shf.l.wrap.b32 %r40, %r{src+3}, %r{src+3}, 24;"
        if arg is None:
            yield f"xor.b32 {d}, {d}, %r40;"
        else:
            yield f"lop3.b32 {d}, {d}, %r40, %r{arg}, 0x96;"
    elif op == "rc":
        yield f"xor.b32 {d}, {d}, %rc{src};"
    elif op != "wait":
        raise ValueError(op)


def emit_ptx(bits):
    name = f"areion{bits}"
    print(f"""
.visible .entry {name}(.param .u64 output, .param .u64 input, .param .u32 count)
.reqntid 64, 1, 1
{{
    .reg .u32 %r<42>, %rc<4>, %round, %index, %block, %count;
    .reg .u64 %in, %out, %table, %key, %addr;
    .reg .pred %p;
    ld.param.u32 %count, [count];
    mov.u32 %block, %ctaid.x;
    mov.u32 %index, %tid.x;
    mad.lo.u32 %index, %block, 64, %index;
    setp.ge.u32 %p, %index, %count;
    @%p ret;
    ld.param.u64 %in, [input];
    ld.param.u64 %out, [output];
    mul.wide.u32 %addr, %index, {bits // 8};
    add.u64 %in, %in, %addr;
    add.u64 %out, %out, %addr;
    mov.u64 %table, areion_data;
    add.u64 %key, %table, 1024;
    mov.u32 %round, 0;""")
    for i in range(bits // 32):
        print(f"    ld.global.u32 %r{i}, [%in+{4*i}];")
    print(f"{name}_round:")
    for i in range(4):
        print(f"    ld.const.u32 %rc{i}, [%key+{4*i}];")
    for op in round_ops(bits):
        for line in ptx_op(*op):
            print("    " + line)
    print(f"""    add.u64 %key, %key, 16;
    add.u32 %round, %round, 1;
    setp.lt.u32 %p, %round, {ROUNDS[bits]};
    @%p bra {name}_round;""")
    for i in range(bits // 32):
        print(f"    st.global.u32 [%out+{4*i}], %r{i};")
    print("    ret;\n}")


def ptx():
    print(""".version 7.0
.target sm_80
.address_size 64

// Research only. T-table addresses depend on the state.
.const .align 16 .u32 areion_data[316] = {""")
    print("    " + ",\n    ".join(table_lines()) + "\n};")
    for bits in ROUNDS:
        emit_ptx(bits)


def amd_op(op, dst, src, arg):
    d, s = f"v{dst}", f"v{src}"
    if op == "lookup":
        # SDWA selects the byte before shifting it to a dword offset.
        yield f"v_lshlrev_b32_sdwa {d}, 2, {s} dst_unused:UNUSED_PAD src1_sel:BYTE_{arg}"
        yield f"global_load_dword {d}, {d}, s[8:9]"
    elif op == "wait":
        yield "s_waitcnt vmcnt(0)"
    elif op == "last":
        # v_perm selects bytes 0..3 from its second source, 4..7 from its first.
        yield f"v_perm_b32 v40, v{src+1}, {s}, s2"
        yield f"v_perm_b32 v41, v{src+3}, v{src+2}, s2"
        yield f"v_perm_b32 {d}, v41, v40, s3"
    elif op == "mix":
        yield f"v_alignbit_b32 v40, v{src+1}, v{src+1}, 24"
        yield f"v_alignbit_b32 v41, v{src+2}, v{src+2}, 16"
        yield f"v_xor_b32 {d}, {s}, v40"
        yield f"v_alignbit_b32 v40, v{src+3}, v{src+3}, 8"
        yield f"v_xor_b32 {d}, {d}, v41"
        yield f"v_xor_b32 {d}, {d}, v40"
        if arg is not None:
            yield f"v_xor_b32 {d}, {d}, v{arg}"
    elif op == "rc":
        if src == 0:
            yield "s_waitcnt lgkmcnt(0)"
        yield f"v_xor_b32 {d}, s{12+src}, {d}"
    else:
        raise ValueError(op)


def emit_amd(bits, target):
    name = f"areion{bits}"
    print(f"""
.text
.protected {name}
.globl {name}
.p2align 8
.type {name},@function
{name}:
    s_load_dwordx4 s[4:7], s[0:1], 0
    s_load_dword s3, s[0:1], 16
    s_lshl_b32 s2, s2, 6
    v_add_u32 v0, s2, v0
    s_waitcnt lgkmcnt(0)
    v_cmp_gt_u32 vcc, s3, v0
    s_and_b64 exec, exec, vcc
    s_cbranch_execz .L{name}_done
    v_mov_b32 v1, 0
    v_lshlrev_b64 v[0:1], {5 if bits == 256 else 6}, v[0:1]
    v_mov_b32 v43, s5
    v_add_co_u32 v42, vcc, s4, v0
    v_addc_co_u32 v43, vcc, v43, v1, vcc
    v_mov_b32 v45, s7
    v_add_co_u32 v44, vcc, s6, v0
    v_addc_co_u32 v45, vcc, v45, v1, vcc""")
    for i in range(0, bits // 32, 4):
        print(f"    global_load_dwordx4 v[{i}:{i+3}], v[44:45], off offset:{4*i}")
    print(f"""    s_getpc_b64 s[8:9]
    s_add_u32 s8, s8, areion_data@rel32@lo+4
    s_addc_u32 s9, s9, areion_data@rel32@hi+12
    s_mov_b32 s2, 0x00000501
    s_mov_b32 s3, 0x05040100
    s_mov_b32 s10, 1024
    s_waitcnt vmcnt(0)
.L{name}_round:
    s_load_dwordx4 s[12:15], s[8:9], s10""")
    for op in round_ops(bits):
        for line in amd_op(*op):
            print("    " + line)
    print(f"""    s_add_u32 s10, s10, 16
    s_cmp_lt_u32 s10, {1024+16*ROUNDS[bits]}
    s_cbranch_scc1 .L{name}_round""")
    for i in range(0, bits // 32, 4):
        print(f"    global_store_dwordx4 v[42:43], v[{i}:{i+3}], off offset:{4*i}")
    print(f"""    s_waitcnt vmcnt(0)
.L{name}_done:
    s_endpgm
.size {name}, .-{name}

.section .rodata,"a",@progbits
.p2align 6
.amdhsa_kernel {name}
    .amdhsa_group_segment_fixed_size 0
    .amdhsa_private_segment_fixed_size 0
    .amdhsa_kernarg_size 24
    .amdhsa_user_sgpr_kernarg_segment_ptr 1
    .amdhsa_system_sgpr_workgroup_id_x 1
    .amdhsa_system_vgpr_workitem_id 0
    .amdhsa_next_free_vgpr 46
    .amdhsa_next_free_sgpr 16
    .amdhsa_accum_offset 48
    .amdhsa_reserve_vcc 1""")
    # gfx942 has architected flat scratch and rejects the reservation directive.
    if target == "gfx90a":
        print("    .amdhsa_reserve_flat_scratch 0")
    print(".end_amdhsa_kernel")


def amd(target="gfx90a"):
    if target not in AMD_TARGETS:
        raise ValueError(f"unsupported AMDGPU target: {target}")
    triple = f"amdgcn-amd-amdhsa-unknown-{target}"
    print(f""".amdgcn_target "{triple}"
.amdhsa_code_object_version 5

; Research only. T-table addresses depend on the state.
.section .rodata,"a",@progbits
.p2align 4
areion_data:""")
    for row in table_lines():
        print("    .long " + row)
    for bits in ROUNDS:
        emit_amd(bits, target)
    print(f"""
.amdgpu_metadata
---
amdhsa.version: [1, 2]
amdhsa.target: {triple}
amdhsa.kernels:""")
    for bits in ROUNDS:
        print(f"""  - .name: areion{bits}
    .symbol: areion{bits}.kd
    .kernarg_segment_size: 24
    .kernarg_segment_align: 8
    .group_segment_fixed_size: 0
    .private_segment_fixed_size: 0
    .reqd_workgroup_size: [64, 1, 1]
    .max_flat_workgroup_size: 64
    .wavefront_size: 64
    .sgpr_count: 20
    .vgpr_count: 46
    .args:
      - {{ .name: output, .offset: 0, .size: 8, .value_kind: global_buffer, .address_space: global }}
      - {{ .name: input, .offset: 8, .size: 8, .value_kind: global_buffer, .address_space: global, .is_const: true }}
      - {{ .name: count, .offset: 16, .size: 4, .value_kind: by_value }}""")
    print("...\n.end_amdgpu_metadata")


def generate(outdir, ptxas=None):
    outdir.mkdir(parents=True, exist_ok=True)
    for target in AMD_TARGETS:
        source = outdir / f"areion-{target}.s"
        with source.open("w", encoding="ascii") as file, redirect_stdout(file):
            amd(target)
    source = outdir / "areion.ptx"
    with source.open("w", encoding="ascii") as file, redirect_stdout(file):
        ptx()
    # PTX declares the minimum SM. Let ptxas schedule and encode each cubin.
    if ptxas:
        for target in NVIDIA_TARGETS:
            output = outdir / f"areion-{target}.cubin"
            subprocess.run([ptxas, f"-arch={target}", "-O3", "-v", source, "-o", output],
                           check=True)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("outdir", type=Path)
    parser.add_argument("--ptxas", metavar="EXE",
                        help="also build cubins for " + ", ".join(NVIDIA_TARGETS))
    args = parser.parse_args()
    generate(args.outdir, args.ptxas)
