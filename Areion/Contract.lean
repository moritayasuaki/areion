import Areion.NoWrap
import Areion.Trace

/-! The checked interpreter and the 64-bit memory model agree on the same
    execution. Only public addresses and the choice of routine fix the trace. -/
namespace Areion.Contract
open NoWrap Trace

/-- Permissions for the separate public, immutable vector constant area. -/
structure Table (base : Addr) (readable : Addr → Prop) : Prop where
  bound : base.toNat + 16 * constants.length ≤ 2^64
  access : ∀ a : Addr, base.toNat ≤ a.toNat →
    a.toNat < base.toNat + 16 * constants.length → readable a

def permitted (readable writable : Addr → Prop) : Event → Prop
  | .load a => a < 2^64 ∧ readable (BitVec.ofNat 64 a)
  | .store a => a < 2^64 ∧ writable (BitVec.ofNat 64 a)
  | .constant a => ∀ j < 16, a + j < 2^64 ∧ readable (BitVec.ofNat 64 (a + j))
  | _ => True

variable {w : Width} {src dst base : Addr} {rd wr : Addr → Prop}

private theorem byte_allowed {p : Addr} {ok : Addr → Prop}
    (h : Buffer w p ok) (i : Nat) (hi : i < Safety.size w) :
    p.toNat + i < 2^64 ∧ ok (BitVec.ofNat 64 (p.toNat + i)) := by
  have lim := h.bound
  unfold fits at lim
  have fit : p.toNat + i < 2^64 := by omega
  have eq := Nat.mod_eq_of_lt fit
  exact ⟨fit, h.access _ (by rw [BitVec.toNat_ofNat, eq]; omega)
    (by rw [BitVec.toNat_ofNat, eq]; omega)⟩

theorem all_permitted (cpu : CPU) (dir : Direction)
    (hs : Buffer w src rd) (hd : Buffer w dst wr) (ht : Table base rd) :
    ∀ e ∈ publicTrace cpu w dir src.toNat dst.toNat base.toNat ++ [.ret],
      permitted rd wr e := by
  intro e he
  simp only [publicTrace, List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at he
  rcases he with ((h | (rfl | h)) | h) | rfl
  · obtain ⟨i, hi, rfl⟩ := List.mem_map.mp h
    exact byte_allowed hs i (List.mem_range.mp hi)
  · trivial
  · obtain ⟨row, hr, he⟩ := List.mem_flatMap.mp h
    rcases List.mem_cons.mp he with rfl | hop
    · have valid := List.all_eq_true.mp (initialized cpu w dir).1 row hr
      simp only [validRow, Bool.and_eq_true, beq_iff_eq] at valid
      obtain ⟨hk, _⟩ := List.getElem?_eq_some_iff.mp valid.1
      intro j hj
      have bound := ht.bound
      have fit : base.toNat + 16 * constants.idxOf row.rc + j < 2^64 := by omega
      refine ⟨fit, ht.access _ ?_ ?_⟩ <;>
        rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt fit] <;> omega
    · obtain ⟨_, _, rfl⟩ := List.mem_map.mp hop
      trivial
  · obtain ⟨i, hi, rfl⟩ := List.mem_map.mp h
    exact byte_allowed hd i (List.mem_range.mp hi)
  · trivial

/-- One finite trace works for every initial memory and scratch file. Every
    access has permission, and the resulting bytes agree at every 64-bit
    address with the modular execution, even when the buffers overlap. -/
theorem safe_execution (cpu : CPU) (dir : Direction)
    (hs : Buffer w src rd) (hd : Buffer w dst wr) (ht : Table base rd) :
    ∃ t : List Event, (∀ e ∈ t, permitted rd wr e) ∧
      ∀ (m : Mem) (f : File), ∃ out : Safety.Memory,
        run cpu w dir src.toNat dst.toNat base.toNat (liftMem m) f = some (out, t) ∧
        ∀ a : Addr, out a.toNat = NoWrap.execute cpu w dir m src dst a := by
  refine ⟨_, all_permitted cpu dir hs hd ht, ?_⟩
  intro m f
  exact ⟨_, run_correct _ _ _ _ _ _ _ _, fun a =>
    (execute_agrees cpu dir m a hs.bound hd.bound).symm⟩

end Areion.Contract
