import Areion.Proof
import Areion.Safety

/-!
Compose the register semantics with the byte-transfer model. Addresses are
natural numbers. The source may overlap the destination in either direction.
-/
namespace Areion

/-- Little-endian load from the input snapshot. Missing bytes are zero, so
the unused high lanes of a 32-byte input never read beyond the snapshot. -/
def loadBlock (xs : List (BitVec 8)) (off : Nat) : Block :=
  (List.range 16).foldl (fun b i =>
    b ||| ((xs[off + i]?.getD 0).setWidth 128 <<< (8 * i))) 0

def loadState (xs : List (BitVec 8)) : State :=
  ⟨loadBlock xs 0, loadBlock xs 16, loadBlock xs 32, loadBlock xs 48⟩

/-- Byte i in the little-endian serialization of the four logical lanes. -/
def packedByte (s : State) (i : Nat) : BitVec 8 :=
  let lane := match i / 16 with
    | 0 => s.a
    | 1 => s.b
    | 2 => s.c
    | _ => s.d
  lane.extractLsb' (8 * (i % 16)) 8

private def inputFile (s : State) : File
  | .r0 => s.a
  | .r1 => s.b
  | .r2 => s.c
  | .r3 => s.d
  | _ => 0

/-- Run the actual instruction rows of the selected register program. -/
def runBytes (cpu : CPU) (w : Width) (dir : Direction)
    (xs : List (BitVec 8)) : Nat → BitVec 8 :=
  let code := program cpu w dir
  let f := code.1.foldl runRow (inputFile (loadState xs))
  packedByte (view code.2 f)

/-- Each output byte equals the corresponding byte of the specification
applied to the original input buffer. No disjointness assumption is needed. -/
theorem bytes_correct (cpu : CPU) (w : Width) (dir : Direction)
    (m : Safety.Memory) (src dst i : Nat) (hi : i < Safety.size w) :
    Safety.execute cpu w dir (runBytes cpu w dir) m src dst (dst + i) =
      packedByte (spec w dir (loadState ((List.range (Safety.size w)).map
        fun j => m (src + j)))) i := by
  rw [Safety.snapshot_result _ _ _ _ _ _ _ _ hi]
  let xs := (List.range (Safety.size w)).map fun j => m (src + j)
  exact congrArg (fun s => packedByte s i)
    (program_correct cpu w dir (inputFile (loadState xs)) rfl)

theorem bytes_unchanged_outside (cpu : CPU) (w : Width) (dir : Direction)
    (m : Safety.Memory) (src dst a : Nat) (h : a < dst ∨ dst + Safety.size w ≤ a) :
    Safety.execute cpu w dir (runBytes cpu w dir) m src dst a = m a :=
  Safety.unchanged_outside cpu w dir _ m src dst a h

end Areion
