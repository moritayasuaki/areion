import Areion.Program

namespace Areion

/-- Vector register and byte offset for each 16-byte load or store. -/
def transfers (rs : List Reg) : List (Reg × Nat) :=
  rs.zipIdx.map fun (r, i) => (r, 16 * i)

namespace Safety

/-!
These are properties of the input and output transfer lists, in memory order.
The caller supplies readable and writable buffers at non-wrapping addresses.
The model uses natural addresses and does not interpret encoded instructions.
-/

def size : Width → Nat
  | .w256 => 32
  | .w512 => 64

/-- Enumerate all byte offsets touched by successive vector transfers. -/
def offsets (plan : List (Reg × Nat)) : List Nat :=
  plan.flatMap fun (_, off) => (List.range 16).map (off + ·)

/-- Any layout visits every byte exactly once, in increasing order. -/
theorem exact_coverage (w : Width) (p : Layout) :
    offsets (transfers (lanes w p)) = List.range (size w) := by
  cases w <;> rfl

theorem access_bounds (w : Width) (p : Layout) (r : Reg) (off : Nat)
    (h : (r, off) ∈ transfers (lanes w p)) : off + 16 ≤ size w := by
  have last : off + 15 ∈ offsets (transfers (lanes w p)) := by
    apply List.mem_flatMap.mpr
    exact ⟨(r, off), h, List.mem_map.mpr ⟨15, List.mem_range.mpr (by decide), rfl⟩⟩
  rw [exact_coverage, List.mem_range] at last
  omega

theorem register_order (w : Width) (p : Layout) :
    (transfers (lanes w p)).map Prod.fst = lanes w p := by
  cases w <;> rfl

theorem distinct_registers (cpu : CPU) (w : Width) (dir : Direction) :
    (lanes w initial).Nodup ∧ (lanes w (program cpu w dir).2).Nodup := by
  cases cpu <;> cases w <;> cases dir <;> decide +kernel

abbrev Memory := Nat → BitVec 8

/-- Execute a sequence of byte writes in transfer order. -/
private def write (dst : Nat) (out : Nat → BitVec 8) (m : Memory) : List Nat → Memory
  | [] => m
  | i :: rest => write dst out (fun a => if a = dst + i then out i else m a) rest

private theorem write_at (dst : Nat) (out : Nat → BitVec 8) (m : Memory)
    (os : List Nat) (a : Nat) :
    write dst out m os a = if dst ≤ a ∧ a - dst ∈ os then out (a - dst) else m a := by
  induction os generalizing m with
  | nil => simp [write]
  | cons i os ih =>
    rw [write, ih]
    simp only [List.mem_cons]
    by_cases ha : a = dst + i
    · subst a
      simp
    · have h : ¬(dst ≤ a ∧ a - dst = i) := by omega
      simp [ha, and_or_left, h]

/-- Read the input lanes, run an arbitrary register computation on the saved
bytes, then write its output lanes. Only the first 32 or 64 result bytes matter. -/
def execute (cpu : CPU) (w : Width) (dir : Direction)
    (core : List (BitVec 8) → Nat → BitVec 8) (m : Memory) (src dst : Nat) : Memory :=
  let loads := transfers (lanes w initial)
  let stores := transfers (lanes w (program cpu w dir).2)
  let snapshot := (offsets loads).map fun i => m (src + i)
  write dst (core snapshot) m (offsets stores)

/-- Every output byte depends on the original source bytes. This also covers
in-place and partially overlapping buffers, in either address order. -/
theorem snapshot_result (cpu : CPU) (w : Width) (dir : Direction)
    (core : List (BitVec 8) → Nat → BitVec 8) (m : Memory) (src dst i : Nat)
    (h : i < size w) :
    execute cpu w dir core m src dst (dst + i) =
      core ((List.range (size w)).map fun j => m (src + j)) i := by
  simp [execute, exact_coverage, write_at, h]

/-- All memory outside the output buffer is preserved. -/
theorem unchanged_outside (cpu : CPU) (w : Width) (dir : Direction)
    (core : List (BitVec 8) → Nat → BitVec 8) (m : Memory) (src dst a : Nat)
    (h : a < dst ∨ dst + size w ≤ a) :
    execute cpu w dir core m src dst a = m a := by
  simp only [execute, exact_coverage, write_at, List.mem_range]
  exact if_neg (by omega)

end Safety
end Areion
