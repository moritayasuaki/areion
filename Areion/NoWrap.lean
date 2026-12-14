import Areion.EndToEnd

/-!
CPU state buffers in a 64-bit address space. Each effective address uses
modular addition. Permissions describe the bytes mapped by the caller.
This models the transfer lists, not virtual address translation or faults.
-/
namespace Areion.NoWrap
open Safety (size offsets)

abbrev Addr := BitVec 64
abbrev Mem := Addr → BitVec 8

def addr (base : Addr) (i : Nat) : Addr := base + BitVec.ofNat 64 i

/-- The exclusive end is a natural number and may equal 2^64. -/
def fits (w : Width) (base : Addr) : Prop := base.toNat + size w ≤ 2^64

structure Buffer (w : Width) (base : Addr) (allowed : Addr → Prop) : Prop where
  bound : fits w base
  access : ∀ a : Addr, base.toNat ≤ a.toNat → a.toNat < base.toNat + size w → allowed a

private theorem add_exact {base : Addr} {i : Nat} (h : base.toNat + i < 2^64) :
    (addr base i).toNat = base.toNat + i := by
  rw [addr, BitVec.toNat_add, BitVec.toNat_ofNat,
      Nat.mod_eq_of_lt (show i < 2^64 by omega), Nat.mod_eq_of_lt h]

/-- The bound is exact, including a last byte at 0xffffffffffffffff. -/
theorem last_byte_iff (w : Width) (base : Addr) :
    fits w base ↔ (addr base (size w - 1)).toNat = base.toNat + (size w - 1) := by
  have pos : 0 < size w := by cases w <;> decide
  unfold fits
  constructor
  · intro h
    exact add_exact (by omega)
  · intro h
    have := (addr base (size w - 1)).isLt
    omega

/-- Every layout visits the exact interval, once in increasing order. -/
theorem exact_footprint {w : Width} {base : Addr} (h : fits w base) (p : Layout) :
    (offsets (transfers (lanes w p))).map (fun i => (addr base i).toNat) =
      (List.range (size w)).map (base.toNat + ·) := by
  rw [Safety.exact_coverage]
  apply List.map_congr_left
  intro i hi
  rw [List.mem_range] at hi
  unfold fits at h
  exact add_exact (by omega)

/-- Both the lane address and each byte within the lane are in bounds.
Use the read permission for the input layout and write permission for the output. -/
theorem transfer_safe {w : Width} {base : Addr} {allowed : Addr → Prop}
    (h : Buffer w base allowed) (p : Layout) {r : Reg} {off j : Nat}
    (t : (r, off) ∈ transfers (lanes w p)) (hj : j < 16) :
    let a := addr (addr base off) j
    a.toNat = base.toNat + off + j ∧ allowed a := by
  have lim := Safety.access_bounds w p r off t
  have bound := h.bound
  unfold fits at bound
  have first : (addr base off).toNat = base.toNat + off := add_exact (by omega)
  have byte := add_exact (base := addr base off) (i := j) (by omega)
  rw [first] at byte
  exact ⟨byte, h.access _ (by omega) (by omega)⟩

/-- Lift a byte-addressed memory to the natural address model. -/
def liftMem (m : Mem) : Safety.Memory := fun a => m (BitVec.ofNat 64 a)

private def store (dst : Addr) (out : Nat → BitVec 8) (m : Mem) : List Nat → Mem
  | [] => m
  | i :: rest => store dst out (fun a => if a = addr dst i then out i else m a) rest

/-- Compute addresses in 64 bits, snapshot all loads, then store in lane order. -/
def execute (cpu : CPU) (w : Width) (dir : Direction) (m : Mem) (src dst : Addr) : Mem :=
  let loads := offsets (transfers (lanes w initial))
  let stores := offsets (transfers (lanes w (program cpu w dir).2))
  let xs := loads.map fun i => m (addr src i)
  store dst (runBytes cpu w dir xs) m stores

private theorem store_at (dst : Addr) (out : Nat → BitVec 8) (m : Mem)
    (os : List Nat) (a : Addr) (h : ∀ i ∈ os, dst.toNat + i < 2^64) :
    store dst out m os a =
      if dst.toNat ≤ a.toNat ∧ a.toNat - dst.toNat ∈ os
      then out (a.toNat - dst.toNat) else m a := by
  induction os generalizing m with
  | nil => simp [store]
  | cons i os ih =>
    rw [store, ih _ (fun j hj => h j (List.mem_cons_of_mem _ hj))]
    have e : a = addr dst i ↔ a.toNat = dst.toNat + i := by
      rw [← BitVec.toNat_inj, add_exact (h i (by simp))]
    by_cases hi : a.toNat = dst.toNat + i
    · simp [e, hi]
    · have no : ¬(dst.toNat ≤ a.toNat ∧ a.toNat - dst.toNat = i) := by omega
      simp [e, hi, and_or_left, no]

variable {w : Width} {src dst : Addr}

/-- The modular-address execution agrees pointwise with the natural model. -/
theorem execute_agrees (cpu : CPU) (dir : Direction) (m : Mem) (a : Addr)
    (hs : fits w src) (hd : fits w dst) :
    execute cpu w dir m src dst a =
      Safety.execute cpu w dir (runBytes cpu w dir) (liftMem m) src.toNat dst.toNat a.toNat := by
  have loads := congrArg (List.map (liftMem m)) (exact_footprint hs initial)
  simp [List.map_map, Function.comp_def, liftMem] at loads
  have bound : ∀ i ∈ List.range (size w), dst.toNat + i < 2^64 := by
    intro i hi
    rw [List.mem_range] at hi
    unfold fits at hd
    omega
  unfold execute
  rw [loads, Safety.exact_coverage, store_at _ _ _ _ _ bound]
  simp only [List.mem_range]
  split
  · rename_i h
    have eq := Safety.snapshot_result cpu w dir (runBytes cpu w dir)
      (liftMem m) src.toNat dst.toNat _ h.2
    rw [Nat.add_sub_of_le h.1] at eq
    exact eq.symm
  · rename_i h
    have out : a.toNat < dst.toNat ∨ dst.toNat + size w ≤ a.toNat := by
      by_cases lt : a.toNat < dst.toNat
      · exact Or.inl lt
      · have nlt : ¬ a.toNat - dst.toNat < size w := fun e => h ⟨Nat.le_of_not_gt lt, e⟩
        exact Or.inr (by omega)
    rw [Areion.bytes_unchanged_outside _ _ _ _ _ _ _ out]
    simp [liftMem]

variable {readable writable : Addr → Prop}

private theorem permitted {base : Addr} {allowed : Addr → Prop}
    (h : Buffer w base allowed) (p : Layout) :
    ∀ i ∈ offsets (transfers (lanes w p)), allowed (addr base i) := by
  rw [Safety.exact_coverage]
  intro i hi
  rw [List.mem_range] at hi
  have lim := h.bound
  unfold fits at lim
  have := add_exact (base := base) (i := i) (by omega)
  exact h.access _ (by omega) (by omega)

/-- Every byte requested by the two actual transfer plans has the appropriate
permission. No alignment or permission outside either buffer is required here. -/
theorem io_permissions (cpu : CPU) (dir : Direction)
    (hs : Buffer w src readable) (hd : Buffer w dst writable) :
    (∀ i ∈ offsets (transfers (lanes w initial)), readable (addr src i)) ∧
    (∀ i ∈ offsets (transfers (lanes w (program cpu w dir).2)), writable (addr dst i)) :=
  ⟨permitted hs _, permitted hd _⟩

/-- Input and output may overlap arbitrarily. Each written byte is computed
from the pre-call source snapshot, even for an in-place call. -/
theorem bytes_correct (cpu : CPU) (dir : Direction) (m : Mem)
    (hs : Buffer w src readable) (hd : Buffer w dst writable) (i : Nat) (hi : i < size w) :
    execute cpu w dir m src dst (addr dst i) =
      packedByte (spec w dir (loadState ((List.range (size w)).map
        fun j => m (addr src j)))) i := by
  have h := hd.bound
  unfold fits at h
  rw [execute_agrees _ _ _ _ hs.bound hd.bound, add_exact (by omega),
      Areion.bytes_correct _ _ _ _ _ _ _ hi]
  simp [liftMem, BitVec.ofNat_add, addr]

/-- No byte outside the output interval changes. -/
theorem frame (cpu : CPU) (dir : Direction) (m : Mem)
    (hs : Buffer w src readable) (hd : Buffer w dst writable) (a : Addr)
    (ha : a.toNat < dst.toNat ∨ dst.toNat + size w ≤ a.toNat) :
    execute cpu w dir m src dst a = m a := by
  rw [execute_agrees _ _ _ _ hs.bound hd.bound, Areion.bytes_unchanged_outside _ _ _ _ _ _ _ ha]
  simp [liftMem]

-- The final legal buffer ends exactly at the maximum address.
example : fits .w256 0xffffffffffffffe0 ∧ ¬ fits .w256 0xffffffffffffffe1 := by
  unfold fits
  decide +kernel

example : fits .w512 0xffffffffffffffc0 ∧ ¬ fits .w512 0xffffffffffffffc1 := by
  unfold fits
  decide +kernel

end Areion.NoWrap
