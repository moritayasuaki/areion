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
  | .enc | .encFrom _ => mix (subShift x) ^^^ y
  | .last => subShift x ^^^ y
  | .dlast => invSubShift x ^^^ y
  | .decPost => invMix (invSubShift x) ^^^ y
  | .dec => invMix (invSubShift x ^^^ y) -- RISC-V VAESDM

def execute (f : File) (i : Instr) : File :=
  fun r => if r = i.dst then applyOp i.op (f i.input) (f i.src) else f r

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
    (primed more : Bool) (hp : valid w p) :
    (body cpu w dir p primed more).all (fun i => i.dst != .zero && i.dst != .key) = true := by
  cases w <;> simp [valid] at hp
  · rcases hp with rfl | rfl <;> cases cpu <;> cases dir <;> cases primed <;> cases more <;> decide
  · rcases hp with rfl | rfl | rfl | rfl <;> cases cpu <;> cases dir <;> cases primed <;> cases more <;> decide

theorem preserves_zero (f : File) (ops : List Instr)
    (h : ops.all (fun i => i.dst != .zero && i.dst != .key) = true) :
    ops.foldl execute f .zero = f .zero := by
  induction ops generalizing f with
  | nil => rfl
  | cons i ops ih =>
    simp only [List.all_cons, Bool.and_eq_true, bne_iff_ne] at h
    rw [List.foldl_cons, ih _ h.2]
    exact if_neg (Ne.symm h.1.1)

-- Interpret the primed registers at *internal* round boundaries. Both
-- ends of the externally visible program always have ordinary byte order.
def unprime (cpu : CPU) (w : Width) (dir : Direction) (primed : Bool) (s : State) : State :=
  if primed then
    match cpu, dir, w with
    | .arm64, .forward, .w256 => ⟨invSubShift s.a, s.b, s.c, s.d⟩
    | .arm64, .forward, .w512 => ⟨invSubShift s.a, s.b, invSubShift s.c, s.d⟩
    | .x86_vex, .inverse, .w512 => ⟨invSubShift s.a, mix s.b, s.c, s.d⟩
    | _, _, _ => s
  else s

set_option maxHeartbeats 12000000 in
theorem row_correct (cpu : CPU) (w : Width) (dir : Direction) (p : Layout)
    (primed more : Bool) (hp : valid w p) (f : File) (hz : f .zero = 0) (k : Block) :
    unprime cpu w dir more (view (rotate w dir p) (runRow f ⟨k, body cpu w dir p primed more⟩)) =
    step w dir (unprime cpu w dir primed (view p f)) k := by
  cases w <;> simp [valid] at hp
  all_goals rcases hp with (rfl | rfl | rfl | rfl)
  all_goals
    cases cpu <;> cases dir <;> cases primed <;> cases more <;>
      simp [unprime, runRow, body, arm, postXor, vex, initial, rotate, view,
        execute, Instr.input, applyOp, step, hz, BitVec.xor_comm, mix_xor]

theorem schedule_correct (cpu : CPU) (w : Width) (dir : Direction)
    (ks : List Block) (p : Layout) (hp : valid w p) (f : File) (hz : f .zero = 0)
    (primed : Bool) (hinit : ks = [] → primed = false) :
    let code := schedule cpu w dir p primed ks
    view code.2 (code.1.foldl runRow f) =
      ks.foldl (step w dir) (unprime cpu w dir primed (view p f)) := by
  induction ks generalizing p f primed with
  | nil => rw [hinit rfl]; rfl
  | cons k ks ih =>
    have h : runRow f ⟨k, body cpu w dir p primed (!ks.isEmpty)⟩ .zero = 0 := by
      unfold runRow
      rw [preserves_zero _ _ (body_preserves cpu w dir p _ _ hp)]
      exact hz
    have next : ks = [] → (!ks.isEmpty) = false := by intro e; simp [e]
    simp only [schedule, List.foldl_cons]
    rw [ih _ (rotate_valid dir hp) _ h _ next, row_correct cpu w dir p _ _ hp f hz]

theorem program_correct (cpu : CPU) (w : Width) (dir : Direction)
    (f : File) (hz : f .zero = 0) :
    let code := program cpu w dir
    view code.2 (code.1.foldl runRow f) = spec w dir (view initial f) := by
  have hp : valid w initial := by cases w <;> simp [valid]
  exact schedule_correct cpu w dir (roundKeys w dir) initial hp f hz false (fun _ => rfl)

end Areion
