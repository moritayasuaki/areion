import Areion.Safety

/-!
Arithmetic of the GPU launch contract in gpu/README.md. The host computes
the grid size with at least 64 bits. The two kernels use 32-bit indices,
64-bit byte offsets and a guard that rejects index ≥ count before state I/O.
These results assume the guard is executed and valid buffers do not wrap.
-/
namespace Areion.Batch
open Safety

def groups (count : Nat) := (count + 63) / 64
def index (group lane : Nat) := group * 64 + lane

/-- The last (possibly inactive) thread index also fits in 32 bits. -/
theorem index_fits {count group lane : Nat} (hc : count < 2^32)
    (hg : group < groups count) (hl : lane < 64) :
    index group lane < 2^32 := by
  unfold groups at hg
  unfold index
  omega

/-- Every active state has exactly one thread, including in a partial group. -/
theorem coverage {count i : Nat} (h : i < count) :
    i / 64 < groups count ∧ i % 64 < 64 ∧ index (i / 64) (i % 64) = i ∧
    ∀ g l, l < 64 → index g l = i → g = i / 64 ∧ l = i % 64 := by
  unfold groups index
  refine ⟨by omega, by omega, by omega, ?_⟩
  intro g l hl he
  omega

/-- The whole state fits within each supplied buffer and the relative
    offsets fit in the wide multiply used by the kernels. -/
theorem state_bounds (w : Width) {count i : Nat} (hc : count < 2^32)
    (active : i < count) :
    i * size w + size w ≤ count * size w ∧ count * size w < 2^64 := by
  cases w <;> simp only [size] <;> omega

/-- Separate states never share an output byte. This also permits equal
    input and output base addresses if a thread reads before it writes. -/
theorem disjoint (w : Width) {i j : Nat} (hlt : i < j) :
    i * size w + size w ≤ j * size w := by
  cases w <;> simp only [size] <;> omega

/-- The first 1024 bytes of the constant area hold the 256 lookup entries.
    The remaining 240 bytes hold fifteen 16-byte round constants. -/
theorem constant_bounds (b : BitVec 8) (w : Width) {round : Nat}
    (hr : round < (keys w).length) :
    4 * b.toNat + 4 ≤ 1024 ∧ 1024 + 16 * round + 16 ≤ 1264 := by
  have hb := b.isLt
  have hk : (keys w).length ≤ 15 := by cases w <;> decide
  omega

end Areion.Batch
