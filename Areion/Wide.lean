import Areion.Trace

/-!
An x86 batch consists of groups of one, two or four 128-bit AES lanes.
Operations act on the same register in all lanes of a group. The model
starts after packing and ends before unpacking. The proofs also check the
logical assignment of contiguous states to groups and byte offsets.
-/
namespace Areion.Wide

/-- There is no wide AESIMC. AESENCLAST and AESDEC with zero round keys
cancel the substitution and leave exactly the inverse column mixing. -/
def expand (i : Instr) : List Instr :=
  match i.op with
  | .imc => [⟨.last, i.dst, .zero⟩, ⟨.dec, i.dst, .zero⟩]
  | _ => [i]

def expandRow (row : Row) : Row := { row with ops := row.ops.flatMap expand }

private def admissible (i : Instr) : Bool :=
  i.dst != .zero && i.op != .dec && (i.op != .imc || i.dst == i.src)

private theorem valid_ops (w : Width) (dir : Direction) :
    (program .x86_vex w dir).1.all (fun row => row.ops.all admissible) = true := by
  cases w <;> cases dir <;> decide +kernel

theorem initialized (w : Width) (dir : Direction) :
    ((program .x86_vex w dir).1.map expandRow).all (Trace.validRow w) = true := by
  cases w <;> cases dir <;> decide +kernel

abbrev VecFile (n : Nat) := Reg → Fin n → Block

variable {n : Nat}

def project (v : VecFile n) (l : Fin n) : File := fun r => v r l

-- On x86 AESDEC adds the key *after* inverse column mixing.
private def simdOp (op : Op) (x y : Block) :=
  match op with
  | .dec => invMix (invSubShift x) ^^^ y
  | _ => applyOp op x y

def executeVec (v : VecFile n) (i : Instr) : VecFile n :=
  fun r l => if r = i.dst then simdOp i.op (v i.input l) (v i.src l) else v r l

def runVec (v : VecFile n) (row : Row) : VecFile n :=
  let start : VecFile n := fun r l => if r = .key then row.rc else v r l
  row.ops.foldl executeVec start

private theorem one_correct (v : VecFile n) (l : Fin n) (hz : v .zero l = 0)
    (i : Instr) (h : admissible i) :
    project ((expand i).foldl executeVec v) l = execute (project v l) i := by
  obtain ⟨op, d, s⟩ := i
  cases op <;> simp [admissible] at h <;> try rfl
  obtain ⟨hd, rfl⟩ := h
  funext r
  by_cases hr : r = d <;> simp [hr, project, expand, executeVec, execute, simdOp, Instr.input, applyOp, hz,
    Ne.symm hd]

private theorem ops_correct (v : VecFile n) (l : Fin n) (hz : v .zero l = 0)
    (ops : List Instr) (h : ops.all admissible) :
    project ((ops.flatMap expand).foldl executeVec v) l =
      ops.foldl execute (project v l) ∧
    (ops.flatMap expand).foldl executeVec v .zero l = 0 := by
  induction ops generalizing v with
  | nil => exact ⟨rfl, hz⟩
  | cons i ops ih =>
    simp only [List.all_cons, Bool.and_eq_true] at h
    have eq := one_correct v l hz i h.1
    have ha := h.1
    simp only [admissible, Bool.and_eq_true, bne_iff_ne] at ha
    have next : (expand i).foldl executeVec v .zero l = 0 := by
      change project _ l .zero = 0
      rw [eq]
      exact (if_neg (Ne.symm ha.1.1)).trans hz
    simp only [List.flatMap_cons, List.foldl_append, List.foldl_cons]
    rw [← eq]
    exact ih _ next h.2

private theorem rows_correct (v : VecFile n) (l : Fin n) (hz : v .zero l = 0)
    (rs : List Row) (h : rs.all (fun row => row.ops.all admissible)) :
    project ((rs.map expandRow).foldl runVec v) l =
      rs.foldl runRow (project v l) := by
  induction rs generalizing v with
  | nil => rfl
  | cons row rs ih =>
    simp only [List.all_cons, Bool.and_eq_true] at h
    let start : VecFile n := fun r l => if r = .key then row.rc else v r l
    have step := ops_correct start l hz row.ops h.1
    simp only [List.map_cons, List.foldl_cons]
    rw [ih (runVec v (expandRow row)) step.2 h.2]
    exact congrArg (rs.foldl runRow ·) step.1

theorem vector_correct (w : Width) (dir : Direction) (v : VecFile n)
    (l : Fin n) (hz : v .zero l = 0) :
    let code := program .x86_vex w dir
    view code.2 (project ((code.1.map expandRow).foldl runVec v) l) =
      spec w dir (view initial (project v l)) := by
  dsimp only
  rw [rows_correct v l hz _ (valid_ops w dir)]
  exact program_correct .x86_vex w dir _ hz

/-- Number of parallel 128-bit states in one vector. -/
inductive Shape where
  | xmm | ymm | zmm
  deriving DecidableEq

def count : Shape → Nat
  | .xmm => 1
  | .ymm => 2
  | .zmm => 4

abbrev Group (p : Shape) := Fin (8 / count p)
abbrev Lane (p : Shape) := Fin (count p)

def index (p : Shape) (g : Group p) (l : Lane p) : Fin 8 :=
  ⟨g.val * count p + l.val, by
    have hg := g.isLt
    have hl := l.isLt
    cases p <;> simp [count] at hg hl ⊢ <;> omega⟩

def slot (p : Shape) (i : Fin 8) : Group p × Lane p :=
  (⟨i.val / count p, by cases p <;> simp [count] <;> omega⟩,
   ⟨i.val % count p, Nat.mod_lt _ (by cases p <;> decide)⟩)

/-- Splitting an input index and recombining its group and lane is a bijection. -/
theorem packing_bijective (p : Shape) :
    (∀ i : Fin 8, index p (slot p i).1 (slot p i).2 = i) ∧
    (∀ (g : Group p) (l : Lane p), slot p (index p g l) = (g, l)) := by
  cases p <;> decide +kernel

def pack (p : Shape) (f : Fin 8 → File) (g : Group p) : VecFile (count p) :=
  fun r l => f (index p g l) r

/-- XMM uses AESIMC directly. YMM and ZMM use the two-operation expansion. -/
def runGroup (p : Shape) (w : Width) (dir : Direction)
    (v : VecFile (count p)) (l : Lane p) : State :=
  let code := program .x86_vex w dir
  if p = .xmm then
    view code.2 (code.1.foldl runRow (project v l))
  else
    view code.2 (project ((code.1.map expandRow).foldl runVec v) l)

def runBatch (p : Shape) (w : Width) (dir : Direction) (f : Fin 8 → File)
    (i : Fin 8) : State :=
  let (g, l) := slot p i
  runGroup p w dir (pack p f g) l

/-- Each result is the specification on its own input, for arbitrary other states. -/
theorem eight_correct (p : Shape) (w : Width) (dir : Direction)
    (f : Fin 8 → File) (hz : ∀ i, f i .zero = 0) (i : Fin 8) :
    runBatch p w dir f i = spec w dir (view initial (f i)) := by
  have eq : project (pack p f (slot p i).1) (slot p i).2 = f i := by
    funext r
    simp only [project, pack, (packing_bijective p).1 i]
  have one (v : VecFile (count p)) (l : Lane p) (h : v .zero l = 0) :
      runGroup p w dir v l = spec w dir (view initial (project v l)) := by
    unfold runGroup
    dsimp only
    split
    · exact program_correct .x86_vex w dir _ h
    · exact vector_correct w dir v l h
  simp only [runBatch]
  rw [one (pack p f (slot p i).1) (slot p i).2 (hz _), eq]

/-- Logical byte locations of one group, in state order within that group. -/
def groupOffsets (p : Shape) (w : Width) (g : Nat) : List Nat :=
  (List.range (count p)).flatMap fun l =>
    (List.range (Safety.size w)).map fun b => (g * count p + l) * Safety.size w + b

/-- Each logical byte belongs to exactly one group and lane, with no padding. -/
theorem exact_coverage (p : Shape) (w : Width) :
    (List.range (8 / count p)).flatMap (groupOffsets p w) =
      List.range (8 * Safety.size w) := by
  cases p <;> cases w <;> decide +kernel

/-- Any 16-byte state column fits in the batch at any non-wrapping base. -/
theorem column_bounds (p : Shape) (w : Width) (g : Group p) (l : Lane p)
    (base col : Nat) (hbase : base + 8 * Safety.size w ≤ 2^64)
    (hcol : col < Safety.size w / 16) :
    let off := (index p g l).val * Safety.size w + 16 * col
    off + 16 ≤ 8 * Safety.size w ∧ base + off + 16 ≤ 2^64 := by
  have hi := (index p g l).isLt
  cases w <;> simp only [Safety.size] at * <;> omega

/-- With identical input and output pointers, writing an earlier state cannot
modify any later input. Same-state loads must still precede its stores. -/
theorem disjoint (w : Width) (i j : Fin 8) (h : i < j)
    (base a b : Nat) (ha : a < Safety.size w) :
    base + i.val * Safety.size w + a < base + j.val * Safety.size w + b := by
  cases w <;> simp only [Safety.size] at * <;> omega

/-!
AVX-512 packing in 128-bit units. The unmasked EVEX.512 VSHUFI32X4 takes
the first two output quarters from source A and the last two from source B.
Each successive two-bit field of the immediate selects one input quarter.
See Intel SDM, volume 2, VSHUFI32X4.
-/
def maskHalf (j : Nat) : Nat := if j == 0 then 0x44 else 0xee
def maskEven : Nat := 0x88
def maskOdd : Nat := 0xdd
def maskInterleave : Nat := 0xd8

abbrev Zmm := Fin 4 → Block
abbrev columns : Width → Nat
  | .w256 => 2
  | .w512 => 4
abbrev Column (w : Width) := Fin (columns w)
abbrev Tile (w : Width) := Column w → Zmm

def shuffle (a b : Zmm) (imm : Nat) (q : Fin 4) : Block :=
  let sel : Fin 4 := ⟨(imm >>> (2 * q.val)) % 4, Nat.mod_lt _ (by decide)⟩
  if q.val < 2 then a sel else b sel

/-- First form the two intermediate vectors for a pair of columns,
then select their even or odd quarters. -/
def transpose (src : Tile .w512) (col : Column .w512) : Zmm :=
  let half := maskHalf (col.val / 2)
  let a := shuffle (src 0) (src 1) half
  let b := shuffle (src 2) (src 3) half
  shuffle a b (if col.val % 2 == 0 then maskEven else maskOdd)

def zmmPack : (w : Width) → Tile w → Tile w
  | .w256 => fun src c =>
    shuffle (src 0) (src 1) (if c.val == 0 then maskEven else maskOdd)
  | .w512 => transpose

def zmmUnpack : (w : Width) → Tile w → Tile w
  | .w256 => fun src j =>
    let tmp := shuffle (src 0) (src 1) (maskHalf j.val)
    shuffle tmp tmp maskInterleave
  | .w512 => transpose

/-- Vector and quarter in a sequence of contiguous 64-byte transfers. -/
def position (w : Width) (s : Fin 4) (c : Column w) : Column w × Fin 4 :=
  let word := s.val * (Safety.size w / 16) + c.val
  (⟨word / 4, by
    have hc := c.isLt
    cases w <;> simp [word, Safety.size, columns] at hc ⊢ <;> omega⟩,
   ⟨word % 4, Nat.mod_lt _ (by decide)⟩)

private theorem four (q : Fin 4) : q = 0 ∨ q = 1 ∨ q = 2 ∨ q = 3 := by
  revert q; decide

/-- Each load routes consecutive 128-bit words to the right state and column.
Each store routes arbitrary result vectors back to exactly those positions. -/
theorem zmm_layout (w : Width) (src : Tile w) (s : Fin 4) (c : Column w) :
    let (j, q) := position w s c
    zmmPack w src c s = src j q ∧ zmmUnpack w src j q = src c s := by
  cases w
  · have two : c = 0 ∨ c = 1 := by revert c; decide
    rcases two with rfl | rfl <;>
      rcases four s with rfl | rfl | rfl | rfl <;> exact ⟨rfl, rfl⟩
  · rcases four c with rfl | rfl | rfl | rfl <;>
      rcases four s with rfl | rfl | rfl | rfl <;> exact ⟨rfl, rfl⟩

/-- The emitter's 64-byte transfer offset plus the selected quarter is
exactly the logical state address checked by column_bounds. -/
theorem zmm_offset (w : Width) (g : Group .zmm) (s : Fin 4) (c : Column w) :
    let (j, q) := position w s c
    (g.val * (Safety.size w / 16) + j.val) * 64 + q.val * 16 =
      (index .zmm g s).val * Safety.size w + 16 * c.val := by
  cases w <;> simp only [position, index, count, Safety.size] <;> omega

end Areion.Wide
