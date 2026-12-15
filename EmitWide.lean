import Areion.Stream
import Areion.Wide

/-! Emit eight-state functions for the x86-64 two-pointer ABI.
    Each AES instruction processes 1, 2 or 4 consecutive independent states.
    Interleave groups in registers to expose independent dependency chains. -/
open Areion

inductive Mode where
  | avx2 | vaes256 | vaes512
  deriving DecidableEq

def Mode.groups : Mode → Nat
  | .vaes512 => 2
  | _ => 4

def Mode.vec : Mode → String
  | .avx2 => "%xmm"
  | .vaes256 => "%ymm"
  | .vaes512 => "%zmm"

def emit (s : String) := IO.println ("    " ++ s)

-- Four concurrent 512-bit states in XMM or four pairs in YMM occupy
-- all 16 registers. In that case use RIP-relative constant operands.
def folded (m : Mode) (w : Width) := m != .vaes512 && w == .w512

def slot (w : Width) (g : Nat) (r : Reg) : Nat :=
  let base := g * (if w == .w256 then 3 else 4)
  match r with
  | .r0 => base
  | .r1 => base + 1
  | .r2 | .t => base + 2
  | .r3 => base + 3
  | .key => 14
  | .zero => 15
  | .u => 99  -- unused, will fail assembly

-- Keep all VAES-512 round constants live across batches. ZMM0..7
-- hold data, 15 holds zero and 16..23 are used by the transpose.
-- The narrower 256-bit state kernels can keep two constants, with
-- register 14 available for the rest. Folded kernels use memory.
def cache (m : Mode) (w : Width) (idx : Nat) : Option Nat :=
  if m == .vaes512 then some (if idx < 7 then 8 + idx else 17 + idx)
  else if w == .w256 && idx < 2 then some (12 + idx)
  else none

theorem cache_separate (m : Mode) (w : Width) :
    let rs := (List.range constants.length).filterMap (cache m w)
    rs.Nodup ∧ (rs.all fun r => if m == .vaes512 then
      (8 ≤ r && r ≤ 14) || (24 ≤ r && r < 32)
      else w == .w256 && 12 ≤ r && r < 14) = true := by
  cases m <;> cases w <;> decide +kernel

def preload (m : Mode) (w : Width) (rows : List Row) : IO Unit := do
  if !folded m w then emit "vpxor %xmm15, %xmm15, %xmm15"
  for row in rows do
    let idx := constants.idxOf row.rc
    if let some r := cache m w idx then
      let load := if m == .vaes512 then "vmovdqa64" else "vmovdqa"
      emit s!"{load} Lwide_rc{idx}(%rip), {m.vec}{r}"

def arithmetic (m : Mode) (w : Width) (rows : List Row) : IO Unit := do
  for row in rows do
    let idx := constants.idxOf row.rc
    let key := s!"Lwide_rc{idx}(%rip)"
    let cached := cache m w idx
    if !folded m w && cached.isNone then emit s!"vmovdqa {key}, {m.vec}14"
    let ops := if m == .avx2 then row.ops else (Wide.expandRow row).ops
    for i in ops do
      let mnemonic := match i.op with
        | .enc | .encFrom _ => "vaesenc"
        | .last => "vaesenclast"
        | .dlast => "vaesdeclast"
        | .imc => "vaesimc"
        | .decPost => "vaesdec"
        | _ => ".error"
      for g in [:m.groups] do
        let reg := fun r => m.vec ++ toString (slot w g r)
        let src := match i.src with
          | .key => if folded m w then key else m.vec ++ toString (cached.getD 14)
          | .zero => if folded m w then "Lwide_zero(%rip)" else reg .zero
          | r => reg r
        if i.op == .imc then emit s!"{mnemonic} {src}, {reg i.dst}"
        else emit s!"{mnemonic} {src}, {reg i.input}, {reg i.dst}"

-- AVX2 has 128-bit AES. Split the contiguous 32-byte transfers into
-- XMM registers, then rejoin each pair of words on the way out.
def xmmIO (load : Bool) (w : Width) (p : Layout) (start : Nat) : IO Unit := do
  let rs := lanes w p
  for g in [:4] do
    for j in [:rs.length / 2] do
      let lo := slot w g (rs[2*j]?.getD .u)
      let hi := slot w g (rs[2*j+1]?.getD .u)
      let off := (start + g) * rs.length * 16 + j * 32
      if load then
        emit s!"vmovdqu {off}(%rsi), %ymm{lo}"
        emit s!"vextracti128 $1, %ymm{lo}, %xmm{hi}"
      else
        emit s!"vinserti128 $1, %xmm{hi}, %ymm{lo}, %ymm{lo}"
        emit s!"vmovdqu %ymm{lo}, {off}(%rdi)"

-- Two states per register. The unaligned insert/extract operates directly
-- on the second state's word, so no gather or scatter is needed.
def ymmIO (load : Bool) (w : Width) (p : Layout) : IO Unit := do
  let rs := lanes w p
  for g in [:4] do
    for (r, j) in (if load then rs.zipIdx.reverse else rs.zipIdx) do
      let a := (2*g * rs.length + j) * 16
      let b := a + rs.length * 16
      let d := slot w g r
      if load then
        emit s!"vmovdqu {a}(%rsi), %xmm{d}"
        -- QEMU before feea87cd reads 32 bytes for a 16-byte VINSERT
        -- memory operand. Load the final word explicitly. Descending
        -- column order leaves this group's r0 available as scratch.
        if g == 3 && j + 1 == rs.length then
          let tmp := slot w g .r0
          emit s!"vmovdqu {b}(%rsi), %xmm{tmp}"
          emit s!"vinserti128 $1, %xmm{tmp}, %ymm{d}, %ymm{d}"
        else
          emit s!"vinserti128 $1, {b}(%rsi), %ymm{d}, %ymm{d}"
      else
        emit s!"vmovdqu %xmm{d}, {a}(%rdi)"
        emit s!"vextracti128 $1, %ymm{d}, {b}(%rdi)"

def shuffle (dst a b : Nat) (mask : Nat) :=
  emit s!"vshufi32x4 ${mask}, %zmm{b}, %zmm{a}, %zmm{dst}"

-- Self-inverse 4x4 transpose in 128-bit units. All 16 input bytes of
-- each AES word stay together. Registers 20..23 are scratch.
def transpose (src dst : Nat → Nat) : IO Unit := do
  for j in [:2] do
    let mask := Wide.maskHalf j
    shuffle (20+2*j) (src 0) (src 1) mask
    shuffle (21+2*j) (src 2) (src 3) mask
  for j in [:2] do
    shuffle (dst (2*j)) (20+2*j) (21+2*j) Wide.maskEven
    shuffle (dst (2*j+1)) (20+2*j) (21+2*j) Wide.maskOdd

def zmmIO (load : Bool) (w : Width) (p : Layout) : IO Unit := do
  let rs := lanes w p
  for g in [:2] do
    let word := fun j => slot w g (rs[j]?.getD .u)
    let tmp := fun (j : Nat) => 16 + j
    let off := fun j => (g * rs.length + j) * 64
    if load then
      for j in [:rs.length] do emit s!"vmovdqu64 {off j}(%rsi), %zmm{tmp j}"
      if w == .w512 then transpose tmp word
      else
        shuffle (word 0) 16 17 Wide.maskEven
        shuffle (word 1) 16 17 Wide.maskOdd
    else
      if w == .w512 then transpose word tmp
      else
        for j in [:2] do
          shuffle (tmp j) (word 0) (word 1) (Wide.maskHalf j)
          shuffle (tmp j) (tmp j) (tmp j) Wide.maskInterleave
      for j in [:rs.length] do emit s!"vmovdqu64 %zmm{tmp j}, {off j}(%rdi)"

def routine (m : Mode) (w : Width) (dir : Direction) : IO Unit := do
  let name := (if w == .w256 then "areion256" else "areion512") ++
              (if dir == .inverse then "_inverse_x8" else "_x8")
  IO.println s!"\n.p2align 6\n.globl SYM({name})\nSYM({name}):"
  Stream.wideStart .x86_vex name
  let (rows, out) := program .x86_vex w dir
  preload m w rows
  Stream.wideLoop name
  for i in [:(if m == .avx2 then 2 else 1)] do
    let transfer := match m with
      | .avx2 => fun load p => xmmIO load w p (4*i)
      | .vaes256 => fun load p => ymmIO load w p
      | .vaes512 => fun load p => zmmIO load w p
    transfer true initial
    arithmetic m w rows
    transfer false out
  IO.println "#ifndef AREION_MANY"
  emit "vzeroupper"
  IO.println "#endif"
  Stream.wideEnd .x86_vex name w
  emit "ret"

def main (args : List String) : IO Unit := do
  let m ← match args with
    | ["x86_avx2"] => pure Mode.avx2
    | ["x86_vaes256"] => pure Mode.vaes256
    | ["x86_vaes512"] => pure Mode.vaes512
    | _ => throw (IO.userError "expected x86_avx2, x86_vaes256 or x86_vaes512")
  IO.println "/* Generated by EmitWide.lean. Run make regen to update. */"
  IO.println "#ifdef __APPLE__\n#define SYM(x) _##x\n#else\n#define SYM(x) x\n#endif\n.text"
  for w in [Width.w256, .w512] do
    for dir in [Direction.forward, .inverse] do routine m w dir
  IO.println "\n.p2align 6\nLwide_zero:\n    .zero 64"
  for (rc, i) in constants.zipIdx do
    IO.println s!"Lwide_rc{i}:"
    let bytes := (List.range 16).map fun j => toString ((rc.toNat >>> (8*j)) % 256)
    emit (".byte " ++ String.intercalate ", " (List.replicate 4 bytes).flatten)
  IO.println "#ifdef __ELF__\n.section .note.GNU-stack,\"\",@progbits\n#endif"
