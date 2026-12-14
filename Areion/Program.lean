import Std

/-! Straight-line register programs. One vector register holds a 16-byte AES
    state. The two additional source registers hold zero and the current RC. -/
namespace Areion

inductive CPU where
  | arm64 | arm64_base | x86_64 | x86_vex | riscv64
  deriving Repr, DecidableEq

inductive Width where
  | w256 | w512
  deriving Repr, DecidableEq

inductive Direction where
  | forward | inverse
  deriving Repr, DecidableEq

inductive Reg where
  | r0 | r1 | r2 | r3 | t | u | key | zero
  deriving Repr, DecidableEq

inductive Op where
  | copy | xor
  | aese | aesd | mc | imc       -- Arm, also x86 AESIMC
  | encFrom (r : Reg)            -- independent first source, VEX.128
  | enc | last | dlast | dec     -- x86 and RISC-V
  | decPost                      -- x86 AESDEC adds the key after InvMixColumns
  deriving Repr, DecidableEq

structure Instr where
  op : Op
  dst : Reg
  src : Reg
  deriving Repr

def Instr.input (i : Instr) : Reg :=
  match i.op with
  | .encFrom r => r
  | _ => i.dst

structure Layout where
  a : Reg
  b : Reg
  c : Reg
  d : Reg
  deriving Repr, DecidableEq

def initial : Layout := ⟨.r0, .r1, .r2, .r3⟩

def rotate (w : Width) (dir : Direction) (p : Layout) : Layout :=
  match w, dir with
  | .w256, _ => ⟨p.b, p.a, p.c, p.d⟩
  | .w512, .forward => ⟨p.b, p.c, p.d, p.a⟩
  | .w512, .inverse => ⟨p.d, p.a, p.b, p.c⟩

-- A finite set of physical register assignments reachable at a round boundary.
def valid (w : Width) (p : Layout) : Prop :=
  match w with
  | .w256 => p = initial ∨ p = ⟨.r1,.r0,.r2,.r3⟩
  | .w512 => p = initial ∨ p = ⟨.r1,.r2,.r3,.r0⟩ ∨
             p = ⟨.r2,.r3,.r0,.r1⟩ ∨ p = ⟨.r3,.r0,.r1,.r2⟩

-- Table 1 of ePrint 2023/794, interpreted as little-endian 128-bit words.
def constants : List (BitVec 128) := [
  0x243f6a8885a308d313198a2e03707344, 0xa4093822299f31d0082efa98ec4e6c89,
  0x452821e638d01377be5466cf34e90c6c, 0xc0ac29b7c97c50dd3f84d5b5b5470917,
  0x9216d5d98979fb1bd1310ba698dfb5ac, 0x2ffd72dbd01adfb7b8e1afed6a267e96,
  0xba7c9045f12c7f9924a19947b3916cf7, 0x801f2e2858efc16636920d871574e690,
  0xa458fea3f4933d7e0d95748f728eb658, 0x718bcd5882154aee7b54a41dc25a59b5,
  0x9c30d5392af26013c5d1b023286085f0, 0xca417918b8db38ef8e79dcb0603a180e,
  0x6c9e0e8bb01e8a3ed71577c1bd314b27, 0x78af2fda55605c60e65525f3aa55ab94,
  0x5748986263e8144055ca396a2aab10b6 ]

def keys (w : Width) : List (BitVec 128) :=
  match w with
  | .w256 => constants.take 10
  | .w512 => constants

def roundKeys (w : Width) (dir : Direction) :=
  match dir with
  | .forward => keys w
  | .inverse => (keys w).reverse

-- Fuse the final XOR with the first substitution of the following round.
-- A primed lane already holds SubBytes/ShiftRows of its logical value.
def arm (w : Width) (dir : Direction) (p : Layout) (primed more : Bool) : List Instr :=
  let ⟨a,b,c,d⟩ := p
  match w, dir with
  | .w256, .forward =>
    (if primed then [] else [⟨.aese,a,.zero⟩]) ++
    [⟨.mc,.t,a⟩, ⟨.aese,.t,.key⟩, ⟨.mc,.t,.t⟩] ++
    (if more then [⟨.aese,.t,b⟩, ⟨.copy,b,.t⟩] else [⟨.xor,b,.t⟩])
  | .w256, .inverse =>
    [⟨.mc,.t,a⟩, ⟨.aesd,a,.zero⟩, ⟨.aese,.t,.key⟩, ⟨.mc,.t,.t⟩, ⟨.xor,b,.t⟩]
  | .w512, .forward =>
    let finish := if more then Op.aese else Op.xor
    (if primed then [] else [⟨.aese,a,.zero⟩, ⟨.aese,c,.zero⟩]) ++
    [⟨.mc,.t,a⟩, ⟨.mc,.u,c⟩, ⟨.aese,c,.key⟩, ⟨.mc,c,c⟩, ⟨finish,b,.t⟩, ⟨finish,d,.u⟩]
  | .w512, .inverse =>
    [⟨.imc,c,c⟩, ⟨.mc,.t,a⟩, ⟨.aesd,c,.zero⟩, ⟨.aesd,a,.zero⟩, ⟨.xor,c,.key⟩,
     ⟨.mc,.u,c⟩, ⟨.aesd,c,.zero⟩, ⟨.xor,b,.t⟩, ⟨.xor,d,.u⟩]

-- AES-NI and Zvkned apply XOR after the AES encryption round. RISC-V
-- implements inverse MixColumns by cancelling the two substitutions.
def postXor (rv : Bool) (w : Width) (dir : Direction) (p : Layout) : List Instr :=
  let ⟨a,b,c,d⟩ := p
  match w, dir with
  | .w256, .forward =>
    [⟨.copy,.t,a⟩, ⟨.enc,.t,.key⟩, ⟨.last,a,.zero⟩, ⟨.enc,.t,b⟩, ⟨.copy,b,.t⟩]
  | .w256, .inverse =>
    [⟨.dlast,a,.zero⟩, ⟨.copy,.t,a⟩, ⟨.enc,.t,.key⟩, ⟨.enc,.t,b⟩, ⟨.copy,b,.t⟩]
  | .w512, .forward =>
    [⟨.copy,.t,a⟩, ⟨.copy,.u,c⟩, ⟨.enc,.t,b⟩, ⟨.enc,.u,d⟩, ⟨.last,a,.zero⟩,
     ⟨.last,c,.key⟩, ⟨.enc,c,.zero⟩, ⟨.copy,b,.t⟩, ⟨.copy,d,.u⟩]
  | .w512, .inverse =>
    (if rv then [⟨.last,c,.zero⟩, ⟨.dec,c,.zero⟩] else [⟨.imc,c,c⟩]) ++
    [⟨.dlast,a,.zero⟩, ⟨.dlast,c,.key⟩, ⟨.dlast,c,.zero⟩, ⟨.copy,.t,a⟩,
     ⟨.copy,.u,c⟩, ⟨.enc,.t,b⟩, ⟨.enc,.u,d⟩, ⟨.copy,b,.t⟩, ⟨.copy,d,.u⟩]

-- Non-destructive VEX.128 instructions use the original lane twice
-- without copying it into a temporary or moving a result back.
def vex (w : Width) (dir : Direction) (p : Layout) (primed more : Bool) : List Instr :=
  let ⟨a,b,c,d⟩ := p
  match w, dir with
  | .w256, .forward =>
    [⟨.encFrom a,.t,.key⟩, ⟨.last,a,.zero⟩, ⟨.encFrom .t,b,b⟩]
  | .w256, .inverse =>
    [⟨.dlast,a,.zero⟩, ⟨.encFrom a,.t,.key⟩, ⟨.encFrom .t,b,b⟩]
  | .w512, .forward =>
    [⟨.encFrom a,b,b⟩, ⟨.encFrom c,d,d⟩, ⟨.last,a,.zero⟩, ⟨.last,c,.key⟩, ⟨.enc,c,.zero⟩]
  | .w512, .inverse =>
    -- At internal boundaries store SS(first) and IMC(second). After the
    -- inverse rotation b and c hold these values. AESDEC(b,a) then gives
    -- IMC(old first) XOR a, the encoded second output. The first output
    -- already has its encoded value in a. Only the endpoints need conversion.
    (if primed then [] else [⟨.imc,c,c⟩]) ++
    (if !primed && more then [⟨.last,b,.zero⟩] else []) ++
    [⟨.dlast,c,.key⟩] ++
    (if more then [⟨.decPost,b,a⟩] else
      [⟨.dlast,a,.zero⟩] ++ (if primed then [⟨.dlast,b,.zero⟩] else []) ++
      [⟨.encFrom a,b,b⟩]) ++
    [⟨.dlast,c,.zero⟩, ⟨.encFrom c,d,d⟩]

def body (cpu : CPU) (w : Width) (dir : Direction) (p : Layout) (primed more : Bool) :=
  let q := if dir == .forward then p else rotate w dir p
  match cpu with
  | .arm64 => arm w dir q primed more
  | .arm64_base => arm w dir q false false
  | .x86_64 => postXor false w dir q
  | .x86_vex => vex w dir q primed more
  | .riscv64 => postXor true w dir q

def lanes (w : Width) (p : Layout) : List Reg :=
  match w with
  | .w256 => [p.a, p.b]
  | .w512 => [p.a, p.b, p.c, p.d]

structure Row where
  rc : BitVec 128
  ops : List Instr

def schedule (cpu : CPU) (w : Width) (dir : Direction) (p : Layout) (primed : Bool) :
    List (BitVec 128) → List Row × Layout
  | [] => ([], p)
  | k :: ks =>
    let tail := schedule cpu w dir (rotate w dir p) (!ks.isEmpty) ks
    (⟨k, body cpu w dir p primed (!ks.isEmpty)⟩ :: tail.1, tail.2)

def program (cpu : CPU) (w : Width) (dir : Direction) :=
  schedule cpu w dir initial false (roundKeys w dir)

def keyStride : Direction → Int
  | .forward => 16
  | .inverse => -16

-- RISC-V materializes the first address once and advances a fixed byte stride.
theorem key_walk (w : Width) (dir : Direction) :
    let offsets := (program .riscv64 w dir).1.map fun row =>
      (16 : Int) * (constants.idxOf row.rc : Int)
    offsets = (List.range offsets.length).map fun (i : Nat) =>
      offsets.headD 0 + (i : Int) * keyStride dir := by
  cases w <;> cases dir <;> decide +kernel

-- VEX.128 folds precisely one constant operand per round into an AES instruction.
theorem vex_keys (w : Width) (dir : Direction) :
    (program .x86_vex w dir).1.all (fun row =>
      (row.ops.filter fun i => i.src == .key).length == 1) = true := by
  cases w <;> cases dir <;> decide +kernel

end Areion
