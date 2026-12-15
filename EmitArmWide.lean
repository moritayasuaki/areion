import Areion.Stream
import Areion.Trace

/-! Eight independent Arm AES states, in scalar byte order. Each state runs
    the proved .arm64 program. A round shares its constant across all live
    states. Interleave instructions in pairs of states, preserving adjacent
    AESE/AESMC instructions for processors that can fuse them. -/
open Areion

namespace ArmWide

def live (w : Width) := if w == .w256 then 8 else 4

-- Keep 16 persistent words in v0..v7 and v16..v23. Only one pair needs
-- scratch at a time. v8..v15 are untouched, including their saved low halves.
def slot (w : Width) (lane : Nat) (r : Reg) : Nat :=
  let base := lane * (Safety.size w / 16)
  let start := if base < 8 then base else base + 8
  match r with
  | .r0 => start
  | .r1 => start + 1
  | .r2 => start + 2
  | .r3 => start + 3
  | .t => 24 + 2 * (lane % 2)
  | .u => 25 + 2 * (lane % 2)
  | .key => 30
  | .zero => 31

def allocated (w : Width) (pair : Nat) : List Nat :=
  (List.range (live w)).flatMap (fun n => (lanes w initial).map (slot w n)) ++
  [2 * pair, 2 * pair + 1].flatMap (fun n => [slot w n .t, slot w n .u]) ++
  [slot w 0 .key, slot w 0 .zero]

theorem registers (w : Width) :
    ((List.range (live w / 2)).all fun pair =>
      let rs := allocated w pair
      decide rs.Nodup && rs.all (fun r => r < 8 || (16 ≤ r && r < 32))) = true := by
  cases w <;> decide +kernel

-- Trace.validRow checks that each row initializes scratch before reading
-- it. No operation writes the shared key or zero, or an unused state word.
theorem reusable (w : Width) (dir : Direction) :
    let rs := (program .arm64 w dir).1
    rs.all (Trace.validRow w) = true ∧
      (rs.all fun row => row.ops.all fun i =>
        (Reg.t :: Reg.u :: lanes w initial).contains i.dst) = true := by
  exact ⟨(Trace.initialized .arm64 w dir).1, by cases w <;> cases dir <;> decide +kernel⟩

def bundles : List Instr → List (List Instr)
  | [] => []
  | [i] => [[i]]
  | i :: j :: rest =>
    if i.op == .aese && j.op == .mc then [i,j] :: bundles rest
    else [i] :: bundles (j :: rest)

theorem preserve_order (ops : List Instr) : (bundles ops).flatten = ops := by
  fun_induction bundles ops <;> simp_all

/-- The two members of a pair keep distinct scratch registers. Filter the
    instruction stream by member to recover its original scalar row. -/
def interleave (bs : List (List Instr)) : List (Bool × Instr) :=
  bs.flatMap fun b => b.map (false, ·) ++ b.map (true, ·)

def select (member : Bool) (p : Bool × Instr) : Option Instr :=
  if p.1 == member then some p.2 else none

theorem projection (member : Bool) (bs : List (List Instr)) :
    (interleave bs).filterMap (select member) = bs.flatten := by
  unfold interleave
  induction bs with
  | nil => rfl
  | cons b bs ih =>
    simp only [List.flatMap_cons, List.filterMap_append, ih, List.flatten_cons]
    cases member <;> simp [List.filterMap_map, Function.comp_def, select]

def projectRow (member : Bool) (row : Row) : Row :=
  { row with ops := (interleave (bundles row.ops)).filterMap (select member) }

theorem lane_correct (w : Width) (dir : Direction) (f : File) (hz : f .zero = 0)
    (member : Bool) :
    let code := program .arm64 w dir
    view code.2 ((code.1.map (projectRow member)).foldl runRow f) =
      spec w dir (view initial f) := by
  have h : projectRow member = id := by
    funext row
    simp [projectRow, projection, preserve_order]
  simp only [h, List.map_id]
  exact program_correct .arm64 w dir f hz

def groupStarts (w : Width) := (List.range (8 / live w)).map (· * live w)

def lane (pair : Nat) (member : Bool) := 2 * pair + member.toNat

theorem all_states (w : Width) :
    (groupStarts w).flatMap (fun start =>
      (List.range (live w / 2)).flatMap fun pair =>
        [false, true].map fun member => start + lane pair member) = List.range 8 := by
  cases w <;> rfl

def accesses (w : Width) (start : Nat) (p : Layout) : List (Nat × Reg × Nat) :=
  (List.range (live w)).flatMap fun n =>
    (transfers (lanes w p)).map fun (r, off) => (n, r, (start + n) * Safety.size w + off)

-- Both transfer plans cover the exact sequence of aligned 16-byte offsets.
-- The base pointers themselves may be unaligned.
theorem word_offsets (w : Width) (p : Layout) :
    ((groupStarts w).flatMap fun start =>
      (accesses w start p).map fun x => x.2.2) =
    (List.range (8 * Safety.size w / 16)).map (16 * ·) := by
  cases w <;> rfl

def emit (s : String) := IO.println ("    " ++ s)

def transfer (w : Width) (start : Nat) (load : Bool) (p : Layout) : IO Unit := do
  for (n, r, addr) in accesses w start p do
    let q := slot w n r
    if load then emit s!"ldr q{q}, [x1, #{addr}]"
    else emit s!"str q{q}, [x0, #{addr}]"

def instruction (w : Width) (n : Nat) (i : Instr) : IO Unit := do
  let d := s!"v{slot w n i.dst}.16b"
  let s := s!"v{slot w n i.src}.16b"
  let op ← match i.op with
    | .aese => pure "aese"
    | .aesd => pure "aesd"
    | .mc => pure "aesmc"
    | .imc => pure "aesimc"
    | .copy => pure "mov"
    | .xor => pure "eor"
    | _ => throw (IO.userError "unexpected operation in Arm64 program")
  if i.op == .xor then emit s!"{op} {d}, {d}, {s}"
  else emit s!"{op} {d}, {s}"

def routine (w : Width) (dir : Direction) : IO Unit := do
  let name := (if w == .w256 then "areion256" else "areion512") ++
              (if dir == .inverse then "_inverse_x8" else "_x8")
  IO.println s!"\n.p2align 6\n.globl SYM({name})\nSYM({name}):"
  Stream.wideStart .arm64 name
  let (rows, out) := program .arm64 w dir
  emit s!"movi v{slot w 0 .zero}.16b, #0"
  Stream.wideLoop name
  for start in groupStarts w do
    transfer w start true initial
    for row in rows do
      emit s!"ldr q{slot w 0 .key}, Larmwide_rc{constants.idxOf row.rc}"
      for pair in [:live w / 2] do
        for (member, i) in interleave (bundles row.ops) do
          instruction w (lane pair member) i
    transfer w start false out
  Stream.wideEnd .arm64 name w
  emit "ret"

end ArmWide

def main : IO Unit := do
  IO.println "/* Generated by EmitArmWide.lean. Run make regen to update. */"
  IO.println "#ifdef __APPLE__\n#define SYM(x) _##x\n#else\n#define SYM(x) x\n#endif\n.text"
  IO.println ".arch armv8-a+crypto"
  for w in [Width.w256, .w512] do
    for dir in [Direction.forward, .inverse] do ArmWide.routine w dir
  IO.println "\n.p2align 6"
  for (rc, i) in constants.zipIdx do
    IO.println s!"Larmwide_rc{i}:"
    let bytes := (List.range 16).map fun j => toString ((rc.toNat >>> (8*j)) % 256)
    ArmWide.emit (".byte " ++ String.intercalate ", " bytes)
  IO.println "#ifdef __ELF__\n.section .note.GNU-stack,\"\",@progbits\n#endif"
