import Areion.Stream
import Areion.Safety
import Areion.Proof

/-! Emit eight independent states for RV64GCV + Zvkned. With LMUL=4,
    VLEN=128 processes four states twice. VLEN ≥ 256 processes all eight
    together. Only the public vector length controls the loop. -/
open Areion

namespace RVWide

-- Byte i of a packed AES lane belongs to state i/16. Gather and scatter
-- use the same public indices, including when the buffers are unaligned.
def offset (w : Width) (i : Nat) := i / 16 * Safety.size w + i % 16

theorem bounds (w : Width) {i j : Nat} (hi : i < 128) (hj : 16*j < Safety.size w) :
    offset w i < 2^16 ∧ 16*j + offset w i < 8 * Safety.size w := by
  cases w <;> simp only [offset, Safety.size] at * <;> omega

theorem unique (w : Width) {i j u v : Nat} (hj : 16*j < Safety.size w)
    (hv : 16*v < Safety.size w) (he : 16*j + offset w i = 16*v + offset w u) :
    i = u ∧ j = v := by
  cases w <;> simp only [offset, Safety.size] at * <;> omega

theorem coverage (w : Width) {n : Nat} (hn : n < 8 * Safety.size w) :
    ∃ i j, i < 128 ∧ 16*j < Safety.size w ∧ 16*j + offset w i = n := by
  refine ⟨n / Safety.size w * 16 + n % 16, n % Safety.size w / 16, ?_⟩
  cases w <;> simp only [offset, Safety.size] at * <;> omega

-- At a forward round boundary the previous round has already copied the
-- temporary into the new first lane (and likewise for the third at 512).
def ready (w : Width) (dir : Direction) (p : Layout) (f : File) : Prop :=
  dir = .inverse ∨ (f .t = f p.a ∧ (w = .w512 → f .u = f p.c))

def trim (w : Width) (dir : Direction) (primed : Bool) (row : Row) : Row :=
  if primed && dir == .forward then
    { row with ops := row.ops.drop (if w == .w256 then 1 else 2) }
  else row

def tune (w : Width) (dir : Direction) (primed : Bool) : List Row → List Row
  | [] => []
  | r :: rs => trim w dir primed r :: tune w dir true rs

private theorem trim_ok (w : Width) (dir : Direction) (primed more : Bool)
    (p : Layout) (hp : valid w p) (f : File) (k : Block)
    (h : primed = true → ready w dir p f) :
    let r := Row.mk k (body .riscv64 w dir p primed more)
    runRow f (trim w dir primed r) = runRow f r ∧
      ready w dir (rotate w dir p) (runRow f r) := by
  cases w <;> simp [valid] at hp
  all_goals rcases hp with (rfl | rfl | rfl | rfl)
  all_goals
    cases dir <;> cases primed <;> simp [ready, initial] at h <;>
      simp [ready, trim, runRow, body, postXor, initial, rotate, execute, Instr.input, applyOp, *]

  all_goals
    funext r
    try obtain ⟨_, _⟩ := h
    cases r <;> simp [execute, Instr.input, applyOp, *]

private theorem tune_ok (w : Width) (dir : Direction) (ks : List Block)
    (p : Layout) (hp : valid w p) (f : File) (primed : Bool)
    (h : primed = true → ready w dir p f) :
    let rs := (schedule .riscv64 w dir p primed ks).1
    (tune w dir primed rs).foldl runRow f = rs.foldl runRow f := by
  induction ks generalizing p f primed with
  | nil => rfl
  | cons k ks ih =>
    obtain ⟨eq, next⟩ := trim_ok w dir primed (!ks.isEmpty) p hp f k h
    simp only [schedule, tune, List.foldl_cons, eq]
    cases ks
    · rfl
    · exact ih _ (rotate_valid dir hp) _ true (fun _ => next)

theorem tuned_correct (w : Width) (dir : Direction) (f : File) (hz : f .zero = 0) :
    let code := program .riscv64 w dir
    view code.2 ((tune w dir false code.1).foldl runRow f) = spec w dir (view initial f) := by
  have hp : valid w initial := by cases w <;> simp [valid]
  simp only [program]
  rw [tune_ok w dir _ _ hp _ false (by simp)]
  exact program_correct .riscv64 w dir f hz

def emit (s : String) := IO.println ("    " ++ s)

-- v0..v15 hold the four data groups. v16..v23 hold the gather indices
-- (EMUL=8), then the two temporaries, then the scatter indices.
-- Scalar AES operands read one 128-bit element group from v24..28 or v31.
def slot (key : Nat) : Reg → Nat
  | .r0 => 0 | .r1 => 4 | .r2 => 8 | .r3 => 12
  | .t => 16 | .u => 20 | .key => 24 + key % 5 | .zero => 31

def transfer (load : Bool) (rs : List Reg) : IO Unit := do
  let (base, op) := if load then ("a1", "vluxei16.v") else ("a0", "vsuxei16.v")
  for (r, j) in rs.zipIdx do
    if j != 0 then emit s!"addi t0, {base}, {16*j}"
    let ptr := if j == 0 then base else "t0"
    emit s!"{op} v{slot 0 r}, ({ptr}), v16"

def arithmetic (rows : List Row) : IO Unit := do
  let mut bank := none
  for row in rows do
    let key := constants.idxOf row.rc
    if bank != some (key / 5) then
      emit s!"lla t1, .Lrv_rc{key / 5}"
      emit "vsetivli zero, 4, e32, m1, ta, ma"
      if bank.isNone then emit "vmv.v.i v31, 0"
      emit "vlseg5e32.v v24, (t1)"
      emit "vsetvli zero, t4, e32, m4, ta, ma"
      bank := some (key / 5)
    for i in row.ops do
      let op := match i.op with
        | .copy => "vmv.v" | .enc => "vaesem" | .last => "vaesef"
        | .dlast => "vaesdf" | .dec => "vaesdm" | _ => ".error"
      let form := if i.op == .copy then "v" else
        if i.src == .key || i.src == .zero then "vs" else "vv"
      emit s!"{op}.{form} v{slot key i.dst}, v{slot key i.src}"

def routine (w : Width) (dir : Direction) : IO Unit := do
  let name := (if w == .w256 then "areion256" else "areion512") ++
              (if dir == .inverse then "_inverse_x8" else "_x8")
  let (rows, out) := program .riscv64 w dir
  IO.println s!"\n.p2align 4\n.globl {name}\n.type {name}, @function\n{name}:"
  Stream.wideStart .riscv64 name
  emit "li t2, 128"
  emit "vsetvli t2, t2, e8, m4, ta, ma"
  emit "srli t4, t2, 2"
  emit s!"slli t5, t2, {if w == .w256 then 1 else 2}"
  emit s!"lla t6, .Lrv_offsets{Safety.size w}"
  emit "vle16.v v16, (t6)"
  -- The last scatter leaves both the indices and vector length intact.
  Stream.wideLoop name
  emit "li t3, 128"
  IO.println s!".Lloop_{name}:"
  transfer true (lanes w initial)
  arithmetic (tune w dir false rows)
  emit "vsetvli zero, t2, e8, m4, ta, ma"
  emit "vle16.v v16, (t6)"
  transfer false (lanes w out)
  emit "add a1, a1, t5"
  emit "add a0, a0, t5"
  emit "sub t3, t3, t2"
  emit s!"bnez t3, .Lloop_{name}"
  Stream.wideEnd .riscv64 name w
  emit "ret"
  IO.println s!".size {name}, .-{name}"

def column (bank word : Nat) : List Nat :=
  ((constants.drop (5*bank)).take 5).map fun rc => (rc.toNat >>> (32*word)) % 2^32

-- Every scalar AES key reads exactly its four words from one of three
-- transposed banks. All keys, including inverse keys, share these tables.
theorem table_correct (w : Width) (dir : Direction) :
    (program .riscv64 w dir).1.all (fun row =>
      let i := constants.idxOf row.rc
      i / 5 < 3 && (List.range 4).all (fun word =>
        (column (i/5) word)[i%5]? == some ((row.rc.toNat >>> (32*word)) % 2^32))) = true := by
  cases w <;> cases dir <;> decide +kernel

def tables : IO Unit := do
  IO.println "\n.section .rodata\n.p2align 4"
  for w in [Width.w256, .w512] do
    IO.println s!".Lrv_offsets{Safety.size w}:"
    for state in [:8] do
      let indices := (List.range 16).map fun i => toString (offset w (state*16+i))
      emit (".half " ++ String.intercalate ", " indices)
  -- vlseg5e32.v reverses this transpose, loading five adjacent keys,
  -- each consisting of four little-endian words, independently of VLEN.
  for bank in [:3] do
    IO.println s!".Lrv_rc{bank}:"
    for word in [:4] do
      let values := (column bank word).map toString
      emit (".word " ++ String.intercalate ", " values)

end RVWide

def main : IO Unit := do
  IO.println "/* Generated by EmitRVWide.lean. Run make regen. */"
  IO.println ".text\n.option push\n.option norelax"
  for w in [Width.w256, .w512] do
    for dir in [Direction.forward, .inverse] do RVWide.routine w dir
  RVWide.tables
  IO.println ".option pop\n.section .note.GNU-stack,\"\",@progbits"
