import Areion.AES
import Areion.Program

/-!
Areion rounds from Figure 1 of ePrint 2023/794. A round includes its final
branch permutation. The inverse undoes that permutation before recovering the
inputs. Neither definition uses the instruction schedules or register layouts.
-/
namespace Areion

/-- The lanes occur in memory order. Areion-256 leaves the last two unchanged. -/
structure State where
  a : Block
  b : Block
  c : Block
  d : Block
  deriving Repr, DecidableEq

def step (w : Width) (dir : Direction) (s : State) (k : Block) : State :=
  match w, dir with
  | .w256, .forward =>
    ⟨s.b ^^^ mix (subShift (mix (subShift s.a) ^^^ k)), subShift s.a, s.c, s.d⟩
  | .w256, .inverse =>
    let a := invSubShift s.b
    ⟨a, s.a ^^^ mix (subShift (mix (subShift a) ^^^ k)), s.c, s.d⟩
  | .w512, .forward =>
    ⟨s.b ^^^ mix (subShift s.a), mix (subShift (subShift s.c ^^^ k)),
     s.d ^^^ mix (subShift s.c), subShift s.a⟩
  | .w512, .inverse =>
    let a := invSubShift s.d
    let c := invSubShift (invSubShift (invMix s.b) ^^^ k)
    ⟨a, s.a ^^^ mix (subShift a), c, s.c ^^^ mix (subShift c)⟩

def spec (w : Width) (dir : Direction) (s : State) : State :=
  (roundKeys w dir).foldl (step w dir) s

private theorem xor_twice (x y : Block) : (x ^^^ y) ^^^ y = x := by
  rw [BitVec.xor_assoc, BitVec.xor_self, BitVec.xor_zero]

theorem step_inverse_forward (w : Width) (s : State) (k : Block) :
    step w .inverse (step w .forward s k) k = s := by
  cases w <;> simp [step, xor_twice]

theorem step_forward_inverse (w : Width) (s : State) (k : Block) :
    step w .forward (step w .inverse s k) k = s := by
  cases w <;> simp [step, xor_twice]

-- This argument applies to every list of round constants.
private theorem reverse_rounds (f g : State → Block → State)
    (cancel : ∀ s k, g (f s k) k = s) (ks : List Block) (s : State) :
    ks.reverse.foldl g (ks.foldl f s) = s := by
  induction ks generalizing s with
  | nil => rfl
  | cons k ks ih =>
    rw [List.foldl_cons, List.reverse_cons, List.foldl_append, ih]
    exact cancel s k

theorem spec_inverse_forward (w : Width) (s : State) :
    spec w .inverse (spec w .forward s) = s :=
  reverse_rounds _ _ (step_inverse_forward w) (keys w) s

theorem spec_forward_inverse (w : Width) (s : State) :
    spec w .forward (spec w .inverse s) = s := by
  have h := reverse_rounds _ _ (step_forward_inverse w) (keys w).reverse s
  rw [List.reverse_reverse] at h
  exact h

end Areion
