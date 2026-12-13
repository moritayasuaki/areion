import Areion.Spec

/-!
Mathematical models of the Wasm round schedule and GPU T-table arithmetic.
These results do not interpret WAT, PTX, or AMDGCN instructions.
-/
namespace Areion.Portable

private def f2from (u k : Block) := mix (subShift (mix u ^^^ k))

/-- Temporaries in wasm/areion.wat. Inverse rounds reuse already substituted
values before recovering the input lanes. -/
def wasmStep (w : Width) (dir : Direction) (s : State) (k : Block) : State :=
  match w, dir with
  | .w256, .forward =>
    let u := subShift s.a
    ⟨s.b ^^^ f2from u k, u, s.c, s.d⟩
  | .w256, .inverse =>
    let u := s.b
    ⟨invSubShift u, s.a ^^^ f2from u k, s.c, s.d⟩
  | .w512, .forward =>
    let u := subShift s.a
    let v := subShift s.c
    ⟨s.b ^^^ mix u, mix (subShift (v ^^^ k)), s.d ^^^ mix v, u⟩
  | .w512, .inverse =>
    let u := s.d
    let v := invSubShift (invMix s.b) ^^^ k
    ⟨invSubShift u, s.a ^^^ mix u, invSubShift v, s.c ^^^ mix v⟩

theorem wasm_step_correct (w : Width) (dir : Direction) (s : State) (k : Block) :
    wasmStep w dir s k = step w dir s k := by
  cases w <;> cases dir <;> simp [wasmStep, step, f2from]

def wasmKeys (w : Width) (dir : Direction) : List Block :=
  let n := match w with | .w256 => 10 | .w512 => 15
  (List.range n).map fun i =>
    let r := match dir with | .forward => i | .inverse => n - 1 - i
    constants[r]!

theorem wasm_keys_correct (w : Width) (dir : Direction) :
    wasmKeys w dir = roundKeys w dir := by
  cases w <;> cases dir <;> decide +kernel

theorem wasm_correct (w : Width) (dir : Direction) (s : State) :
    (wasmKeys w dir).foldl (wasmStep w dir) s = spec w dir s := by
  rw [wasm_keys_correct, show wasmStep w dir = step w dir from
    funext fun t => funext fun k => wasm_step_correct w dir t k]
  rfl

private abbrev Byte := BitVec 8
private def pack (a b c d : Byte) := d ++ c ++ b ++ a

private def xtime (x : Byte) : Byte :=
  (x <<< 1) ^^^ (if x.msb then 0x1b else 0)

private theorem xtime_xor (x y : Byte) : xtime (x ^^^ y) = xtime x ^^^ xtime y := by
  unfold xtime
  rw [BitVec.shiftLeft_xor_distrib, BitVec.msb_xor]
  cases x.msb <;> cases y.msb <;> simp <;> ac_nf <;> simp [← BitVec.xor_assoc]

/-- T0 in gpu/generate.py, with the S-box already applied to its argument. -/
def t0 (x : Byte) := pack (xtime x) x x (x ^^^ xtime x)

theorem t0_extract (x : Byte) : (t0 x).extractLsb' 8 8 = x := by
  revert x
  decide +kernel

private theorem rotations (a b c d : Byte) :
    (pack a b c d).rotateLeft 8 = pack d a b c ∧
    (pack a b c d).rotateLeft 16 = pack c d a b ∧
    (pack a b c d).rotateLeft 24 = pack b c d a := by
  unfold pack
  refine ⟨?_, ?_, ?_⟩
  all_goals
    ext i hi
    simp only [BitVec.getElem_rotateLeft, BitVec.getElem_append]
    grind

def tableColumn (x : BitVec 32) : BitVec 32 :=
  t0 (x.extractLsb' 0 8) ^^^ (t0 (x.extractLsb' 8 8)).rotateLeft 8 ^^^
    (t0 (x.extractLsb' 16 8)).rotateLeft 16 ^^^ (t0 (x.extractLsb' 24 8)).rotateLeft 24

-- This byte formula is definitionally the one used by Areion.mix.
private def mixColumn (x : BitVec 32) : BitVec 32 :=
  let a := x.extractLsb' 0 8
  let b := x.extractLsb' 8 8
  let c := x.extractLsb' 16 8
  let d := x.extractLsb' 24 8
  let row := fun a b c d => xtime (a ^^^ b) ^^^ b ^^^ c ^^^ d
  pack (row a b c d) (row b c d a) (row c d a b) (row d a b c)

theorem column_correct (x : BitVec 32) : tableColumn x = mixColumn x := by
  simp only [tableColumn, t0, rotations, mixColumn, xtime_xor]
  simp only [pack, BitVec.xor_append]
  repeat' first | ac_rfl | congr 1

def onColumns (f : BitVec 32 → BitVec 32) (x : Block) : Block :=
  f (x.extractLsb' 96 32) ++ f (x.extractLsb' 64 32) ++
  f (x.extractLsb' 32 32) ++ f (x.extractLsb' 0 32)

/-- The input bytes already underwent SubBytes and ShiftRows. -/
theorem table_correct (x : Block) : onColumns tableColumn x = mix x := by
  simp only [onColumns, column_correct]
  rfl

-- The generator also packs the unmixed byte of each T0 result for AES Last.
private def lastColumn (x : BitVec 32) : BitVec 32 :=
  let pick := fun i => (t0 (x.extractLsb' i 8)).extractLsb' 8 8
  pack (pick 0) (pick 8) (pick 16) (pick 24)

private theorem last_correct (x : Block) : onColumns lastColumn x = x := by
  simp (disch := decide) only [onColumns, lastColumn, pack, t0_extract,
    BitVec.extractLsb'_append_extractLsb'_eq_extractLsb', BitVec.extractLsb'_eq_self]

/-- The forward arithmetic in gpu/generate.py, starting each table operation
from substituted, shifted bytes. The two outputs share their T0 entries. -/
def gpuStep (w : Width) (s : State) (k : Block) : State :=
  let full := fun x => onColumns tableColumn (subShift x)
  let last := fun x => onColumns lastColumn (subShift x)
  match w with
  | .w256 => ⟨full (full s.a ^^^ k) ^^^ s.b, last s.a, s.c, s.d⟩
  | .w512 => ⟨full s.a ^^^ s.b, full (last s.c ^^^ k), full s.c ^^^ s.d, last s.a⟩

theorem gpu_step_correct (w : Width) (s : State) (k : Block) :
    gpuStep w s k = step w .forward s k := by
  cases w <;> simp only [gpuStep, table_correct, last_correct, step, BitVec.xor_comm]

theorem gpu_correct (w : Width) (s : State) :
    (keys w).foldl (gpuStep w) s = spec w .forward s := by
  rw [show gpuStep w = step w .forward from
    funext fun t => funext fun k => gpu_step_correct w t k]
  rfl

end Areion.Portable
