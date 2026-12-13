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

/-- The four GPU lookup results for each column have already undergone
SubBytes and ShiftRows. Their rotated XORs implement concrete MixColumns. -/
theorem table_correct (x : Block) :
    tableColumn (x.extractLsb' 96 32) ++ tableColumn (x.extractLsb' 64 32) ++
    tableColumn (x.extractLsb' 32 32) ++ tableColumn (x.extractLsb' 0 32) = mix x := by
  simp only [column_correct]
  rfl

end Areion.Portable
