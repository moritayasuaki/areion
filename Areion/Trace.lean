import Areion.EndToEnd

/-!
CPU schedule leakage model. Observe the ordered operations and registers,
byte addresses of transfers, vector constant addresses, and return. Assume
valid non-wrapping buffers, a separate read-only constant table, and atomic
data-independent instruction observations. No decoding, speculation, cache,
or physical timing model is assumed here.
-/
namespace Areion.Trace
open Safety

inductive Event where
  | load (addr : Nat)
  | clearZero
  | constant (addr : Nat)
  | op (i : Instr)
  | store (addr : Nat)
  | ret

def reads (i : Instr) : List Reg :=
  match i.op with
  | .copy | .mc | .imc => [i.src]
  | _ => [i.src, i.input]

/-- In particular, a copy or unary AES operation may initialize its destination. -/
theorem reads_suffice (i : Instr) (f g : File) (h : ∀ r ∈ reads i, f r = g r) :
    Areion.execute f i i.dst = Areion.execute g i i.dst := by
  obtain ⟨op, d, s⟩ := i
  cases op <;> simp [reads, Instr.input] at h <;> simp [Areion.execute, Instr.input, applyOp, *]

-- A row must initialize its own temporaries, even if an earlier row wrote them.
private def ready (w : Width) := Reg.key :: Reg.zero :: lanes w initial

def safe (live : List Reg) : List Instr → Bool
  | [] => true
  | i :: is => (reads i).all live.contains && safe (i.dst :: live) is

def validRow (w : Width) (row : Row) : Bool :=
  constants[constants.idxOf row.rc]? == some row.rc && safe (ready w) row.ops

/-- Every round reads initialized operands and a valid constant. The final
stores select only registers initialized by the input loads. -/
theorem initialized (cpu : CPU) (w : Width) (dir : Direction) :
    let code := program cpu w dir
    code.1.all (validRow w) = true ∧
      (lanes w code.2).all (lanes w initial).contains = true := by
  cases cpu <;> cases w <;> cases dir <;> decide +kernel

-- Fail before executing an operation if any operand is uninitialized.
private def ops (f : File) (live : List Reg) : List Instr → Option (File × List Event)
  | [] => some (f, [])
  | i :: is => do
    guard ((reads i).all live.contains)
    let (g, t) ← ops (Areion.execute f i) (i.dst :: live) is
    return (g, .op i :: t)

private theorem ops_ok (f : File) (live : List Reg) (is : List Instr) (h : safe live is) :
    ops f live is = some (is.foldl Areion.execute f, is.map Event.op) := by
  induction is generalizing f live with
  | nil => rfl
  | cons i is ih =>
    simp only [safe, Bool.and_eq_true] at h
    simp [ops, guard, h.1, ih _ _ h.2]

private def rows (w : Width) (base : Nat) (f : File) : List Row → Option (File × List Event)
  | [] => some (f, [])
  | row :: rest => do
    let j := constants.idxOf row.rc
    let k ← constants[j]?
    let (g, t) ← ops (fun r => if r = .key then k else f r) (ready w) row.ops
    let (out, tail) ← rows w base g rest
    return (out, .constant (base + 16 * j) :: (t ++ tail))

private def rowTrace (base : Nat) (row : Row) : List Event :=
  .constant (base + 16 * constants.idxOf row.rc) :: row.ops.map Event.op

private theorem rows_ok (w : Width) (base : Nat) (f : File) (rs : List Row)
    (h : rs.all (validRow w)) :
    rows w base f rs = some (rs.foldl runRow f, rs.flatMap (rowTrace base)) := by
  induction rs generalizing f with
  | nil => rfl
  | cons row rest ih =>
    simp only [List.all_cons, Bool.and_eq_true] at h
    obtain ⟨hv, hr⟩ := h
    simp only [validRow, Bool.and_eq_true, beq_iff_eq] at hv
    simp [rows, hv.1, ops_ok _ _ _ hv.2, ih _ hr, runRow, rowTrace]

private def setup (s : State) (scratch : File) : File
  | .r0 => s.a
  | .r1 => s.b
  | .r2 => s.c
  | .r3 => s.d
  | .zero => 0
  | r => scratch r

private def stores (m : Memory) (dst : Nat) (out : Nat → BitVec 8) :
    List Nat → Memory × List Event
  | [] => (m, [.ret])
  | i :: is =>
    let tail := stores (fun a => if a = dst + i then out i else m a) dst out is
    (tail.1, .store (dst + i) :: tail.2)

private theorem stores_ok (m : Memory) (dst : Nat) (out : Nat → BitVec 8) (os : List Nat) :
    stores m dst out os =
      ((fun a => if dst ≤ a ∧ a - dst ∈ os then out (a - dst) else m a),
       (os.map fun i => Event.store (dst + i)) ++ [.ret]) := by
  induction os generalizing m with
  | nil => simp [stores]
  | cons i os ih =>
    simp only [stores, ih, List.map_cons, List.cons_append, Prod.mk.injEq, and_true]
    funext a
    by_cases ha : a = dst + i
    · subst a; simp
    · have h : ¬(dst ≤ a ∧ a - dst = i) := by omega
      simp [ha, and_or_left, h]

/-- Snapshot the input before executing any stores, even for overlapping buffers. -/
def run (cpu : CPU) (w : Width) (dir : Direction) (src dst base : Nat)
    (m : Memory) (scratch : File) : Option (Memory × List Event) := do
  let code := program cpu w dir
  let input := (offsets (transfers (lanes w initial))).map fun i =>
    (m (src + i), Event.load (src + i))
  let f := setup (loadState (input.map Prod.fst)) scratch
  let (g, t) ← rows w base f code.1
  guard ((lanes w code.2).all (lanes w initial).contains)
  let out := stores m dst (packedByte (view code.2 g)) (offsets (transfers (lanes w code.2)))
  return (out.1, input.map Prod.snd ++ (.clearZero :: (t ++ out.2)))

def publicTrace (cpu : CPU) (w : Width) (dir : Direction) (src dst base : Nat) : List Event :=
  let os := List.range (size w)
  (os.map fun i => Event.load (src + i)) ++
    (.clearZero :: (program cpu w dir).1.flatMap (rowTrace base)) ++
    (os.map fun i => Event.store (dst + i))

/-- The checked execution always returns, erases to the byte semantics, and
emits exactly the predicted finite sequence of events up to and including ret. -/
theorem run_correct (cpu : CPU) (w : Width) (dir : Direction) (src dst base : Nat)
    (m : Memory) (scratch : File) :
    run cpu w dir src dst base m scratch =
      some (Safety.execute cpu w dir (runBytes cpu w dir) m src dst,
            publicTrace cpu w dir src dst base ++ [.ret]) := by
  obtain ⟨h, hs⟩ := initialized cpu w dir
  have core (s : State) :
      view (program cpu w dir).2 ((program cpu w dir).1.foldl runRow (setup s scratch)) =
        spec w dir s := program_correct cpu w dir _ rfl
  simp [run, guard, exact_coverage, rows_ok _ _ _ _ h, hs, core, stores_ok, publicTrace,
    List.map_map, Function.comp_def]
  funext a
  by_cases ha : dst ≤ a ∧ a - dst < size w
  · rw [if_pos ha]
    simpa [Nat.add_sub_of_le ha.1] using (bytes_correct cpu w dir m src dst (a - dst) ha.2).symm
  · rw [if_neg ha, bytes_unchanged_outside cpu w dir m src dst a (by omega)]

/-- The two initial memories and all scratch register values can differ. -/
theorem noninterference (cpu : CPU) (w : Width) (dir : Direction) (src dst base : Nat)
    (m₁ m₂ : Memory) (f₁ f₂ : File) :
    (run cpu w dir src dst base m₁ f₁).map Prod.snd =
    (run cpu w dir src dst base m₂ f₂).map Prod.snd := by
  rw [run_correct, run_correct]
  rfl

end Areion.Trace
