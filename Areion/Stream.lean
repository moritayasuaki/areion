import Areion.Many

/-! Lean emitter helpers for the optional count-based ABI. The library is
    assembled from one scalar and one compatible x8 source. Scalar and x8
    entry points share their respective loops with the count-based entry.
    The two-pointer standalone archives omit these hooks entirely. -/
namespace Areion.Stream

def block (lines : List String) : IO Unit := do
  IO.println "#ifdef AREION_MANY"
  for line in lines do IO.println line
  IO.println "#endif"

def scalarStart (cpu : CPU) (name : String) : IO Unit := do
  let tail := s!"Ltail_{name}"
  let done := s!"Ldone_{name}"
  match cpu with
  | .arm64 | .arm64_base => block ["    mov x2, #1", s!"{tail}:", s!"    cbz x2, {done}"]
  | .riscv64 => block ["    li a2, 1", s!"{tail}:", s!"    beqz a2, {done}"]
  | _ => block ["    movl $1, %edx", s!"{tail}:", "    testq %rdx, %rdx", s!"    jz {done}"]

def scalarEnd (cpu : CPU) (name : String) (w : Width) : IO Unit := do
  let step := Safety.size w
  let again := s!"Ltail_{name}"
  let done := s!"Ldone_{name}:"
  match cpu with
  | .arm64 | .arm64_base =>
    block [s!"    add x0, x0, #{step}", s!"    add x1, x1, #{step}",
      "    subs x2, x2, #1", s!"    b.ne {again}", done]
  | .riscv64 =>
    block [s!"    addi a0, a0, {step}", s!"    addi a1, a1, {step}",
      "    addi a2, a2, -1", s!"    bnez a2, {again}", done]
  | _ =>
    block [s!"    addq ${step}, %rdi", s!"    addq ${step}, %rsi",
      "    decq %rdx", s!"    jnz {again}", done]

def wideStart (cpu : CPU) (name : String) : IO Unit := do
  let stem := (name.dropEnd 3).toString
  let sym := s!"SYM({stem}_many)"
  let entry := match cpu with
    | .arm64 | .arm64_base => "    mov x2, #8"
    | .riscv64 => "    li a2, 8"
    | _ => "    movl $8, %edx"
  let test := match cpu with
    | .arm64 | .arm64_base => ["    cmp x2, #8", s!"    b.lo Ltail_{stem}"]
    | .riscv64 => ["    li t0, 8", s!"    bltu a2, t0, Ltail_{stem}"]
    | _ => ["    cmpq $8, %rdx", s!"    jb Ltail_{stem}"]
  block ([entry, s!".globl {sym}", s!"{sym}:"] ++ test)

-- Constant loads between wideStart and wideLoop execute once per call.
def wideLoop (name : String) : IO Unit := do
  let stem := (name.dropEnd 3).toString
  block [s!"Lbatch_{stem}:"]

def wideEnd (cpu : CPU) (name : String) (w : Width) : IO Unit := do
  let stem := (name.dropEnd 3).toString
  let step := 8 * Safety.size w
  match cpu with
  | .arm64 | .arm64_base =>
    block [s!"    add x0, x0, #{step}", s!"    add x1, x1, #{step}",
      "    sub x2, x2, #8", "    cmp x2, #8", s!"    b.hs Lbatch_{stem}",
      s!"    cbnz x2, Ltail_{stem}"]
  | .riscv64 =>
    -- The vector-length loop has already advanced a0 and a1.
    block ["    addi a2, a2, -8", "    li t0, 8", s!"    bgeu a2, t0, Lbatch_{stem}",
      s!"    bnez a2, Ltail_{stem}"]
  | _ =>
    block [s!"    addq ${step}, %rdi", s!"    addq ${step}, %rsi",
      "    subq $8, %rdx", "    cmpq $8, %rdx", s!"    jae Lbatch_{stem}",
      "    vzeroupper", "    testq %rdx, %rdx", s!"    jnz Ltail_{stem}"]

end Areion.Stream
