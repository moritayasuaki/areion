import Areion.Spec

/-! Instruction semantics on 128-bit registers. Neither the assembler nor
    instruction decoding is part of this model. Registers 6 and 7 are loaded
    with the current round constant and zero before the modeled arithmetic. -/
namespace Areion

abbrev File := Reg → Block

def view (p : Layout) (f : File) : State := ⟨f p.a, f p.b, f p.c, f p.d⟩

def applyOp (op : Op) (x y : Block) : Block :=
  match op with
  | .copy => y
  | .xor => x ^^^ y
  | .aese => subShift (x ^^^ y)
  | .aesd => invSubShift (x ^^^ y)
  | .mc => mix y
  | .imc => invMix y
  | .enc => mix (subShift x) ^^^ y
  | .last => subShift x ^^^ y
  | .dlast => invSubShift x ^^^ y
  | .dec => invMix (invSubShift x ^^^ y) -- RISC-V VAESDM

def execute (f : File) (i : Instr) : File :=
  fun r => if r = i.dst then applyOp i.op (f i.dst) (f i.src) else f r

def runRow (f : File) (row : Row) : File :=
  let start : File := fun r => if r = .key then row.rc else f r
  row.ops.foldl execute start

theorem rotate_valid {w : Width} {p : Layout} (dir : Direction)
    (hp : valid w p) : valid w (rotate w dir p) := by
  cases w <;> cases dir <;> simp [valid] at hp <;>
    rcases hp with (rfl | rfl | rfl | rfl) <;> simp [valid, rotate, initial]

-- Key and zero are never instruction destinations. In particular a single
-- zero initialization in the prologue suffices for the entire routine.
theorem body_preserves (cpu : CPU) (w : Width) (dir : Direction) (p : Layout)
    (hp : valid w p) :
    (body cpu w dir p).all (fun i => i.dst != .zero && i.dst != .key) = true := by
  cases w <;> simp [valid] at hp
  · rcases hp with rfl | rfl <;> cases cpu <;> cases dir <;> decide
  · rcases hp with rfl | rfl | rfl | rfl <;> cases cpu <;> cases dir <;> decide

theorem preserves_zero (f : File) (ops : List Instr)
    (h : ops.all (fun i => i.dst != .zero && i.dst != .key) = true) :
    ops.foldl execute f .zero = f .zero := by
  induction ops generalizing f with
  | nil => rfl
  | cons i ops ih =>
    simp only [List.all_cons, Bool.and_eq_true, bne_iff_ne] at h
    rw [List.foldl_cons, ih _ h.2]
    exact if_neg (Ne.symm h.1.1)

set_option maxHeartbeats 4000000 in
theorem row_correct (cpu : CPU) (w : Width) (dir : Direction) (p : Layout)
    (hp : valid w p) (f : File) (hz : f .zero = 0) (k : Block) :
    view (rotate w dir p) (runRow f ⟨k, body cpu w dir p⟩) =
    step w dir (view p f) k := by
  cases w <;> simp [valid] at hp
  all_goals rcases hp with (rfl | rfl | rfl | rfl)
  all_goals
    cases cpu <;> cases dir <;>
      simp [runRow, body, arm, postXor, initial, rotate, view, execute, applyOp,
        step, hz, BitVec.xor_comm]

theorem schedule_correct (cpu : CPU) (w : Width) (dir : Direction)
    (ks : List Block) (p : Layout) (hp : valid w p) (f : File) (hz : f .zero = 0) :
    let code := schedule cpu w dir p ks
    view code.2 (code.1.foldl runRow f) = ks.foldl (step w dir) (view p f) := by
  induction ks generalizing p f with
  | nil => rfl
  | cons k ks ih =>
    have h : runRow f ⟨k, body cpu w dir p⟩ .zero = 0 := by
      unfold runRow
      rw [preserves_zero _ _ (body_preserves cpu w dir p hp)]
      exact hz
    simp only [schedule, List.foldl_cons]
    rw [ih _ (rotate_valid dir hp) _ h, row_correct cpu w dir p hp f hz]

theorem program_correct (cpu : CPU) (w : Width) (dir : Direction)
    (f : File) (hz : f .zero = 0) :
    let code := program cpu w dir
    view code.2 (code.1.foldl runRow f) = spec w dir (view initial f) := by
  apply schedule_correct cpu w dir (roundKeys w dir) initial _ f hz
  cases w <;> simp [valid]

end Areion
