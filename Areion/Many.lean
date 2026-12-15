import Areion.Safety

/-! Count-based CPU dispatch. Finish full groups of eight before running
    the scalar tail. All loop control depends on the public state count. -/
namespace Areion.Many

def groups (n : Nat) := n / 8
def tail (n : Nat) := n % 8

theorem coverage (n : Nat) : 8 * groups n + tail n = n ∧ tail n < 8 := by
  unfold groups tail
  omega

theorem advance {n : Nat} (h : 8 ≤ n) :
    groups n = 1 + groups (n - 8) ∧ tail (n - 8) = tail n := by
  unfold groups tail
  omega

theorem exactly_once {n i : Nat} (h : i < n) :
    (i / 8 < groups n ∧ (i / 8) * 8 + i % 8 = i ∧ i % 8 < 8) ∨
    (i / 8 = groups n ∧ i % 8 < tail n ∧ groups n * 8 + i % 8 = i) := by
  unfold groups tail
  omega

-- Includes first and last bytes of the last state, even when its final
-- byte is at address 2^64 - 1. No dereference at the one-past pointer.
theorem addresses (w : Width) {base n i k : Nat}
    (fits : base + n * Safety.size w ≤ 2^64) (h : i + k ≤ n)
    (kpos : 0 < k) :
    base + i * Safety.size w < 2^64 ∧
    base + i * Safety.size w + k * Safety.size w ≤ base + n * Safety.size w := by
  cases w <;> simp only [Safety.size] at * <;> omega

end Areion.Many
