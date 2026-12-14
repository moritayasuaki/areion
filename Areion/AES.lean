import Std

/-!
AES byte operations from FIPS 197, §§4–5. The low byte of a 128-bit block
is the first byte in memory, as in a little-endian AArch64 vector load.
-/

namespace Areion

abbrev Block := BitVec 128

private abbrev Byte := BitVec 8
private abbrev Column := BitVec 32

-- Multiply by X modulo X⁸ + X⁴ + X³ + X + 1.
private def xtime (x : Byte) : Byte :=
  (x <<< 1) ^^^ (if x.msb then 0x1b else 0)

private def mulAux : Nat → Byte → Byte → Byte
  | 0, _, _ => 0
  | n + 1, x, y =>
    (if y.getLsbD 0 then x else 0) ^^^ mulAux n (xtime x) (y >>> 1)

private def mul := mulAux 8

-- The AES S-box uses x^254, which also maps zero to zero.
private def reciprocal (x : Byte) : Byte :=
  let x2 := mul x x
  let x4 := mul x2 x2
  let x8 := mul x4 x4
  let x16 := mul x8 x8
  let x32 := mul x16 x16
  let x64 := mul x32 x32
  let x128 := mul x64 x64
  mul (mul (mul x2 x4) (mul x8 x16)) (mul (mul x32 x64) x128)

private def sbox (x : Byte) : Byte :=
  let a := reciprocal x
  a ^^^ a.rotateLeft 1 ^^^ a.rotateLeft 2 ^^^ a.rotateLeft 3 ^^^ a.rotateLeft 4 ^^^ 0x63

private def invSbox (x : Byte) : Byte :=
  reciprocal (x.rotateLeft 1 ^^^ x.rotateLeft 3 ^^^ x.rotateLeft 6 ^^^ 0x05)

private theorem invSbox_sbox : ∀ x : Byte, invSbox (sbox x) = x := by
  decide +kernel

private theorem sbox_invSbox : ∀ x : Byte, sbox (invSbox x) = x := by
  decide +kernel

private def pack {n : Nat} (a b c d : BitVec n) : BitVec (n + n + n + n) :=
  d ++ c ++ b ++ a

private theorem extract_self {n i : Nat} {x : BitVec n} (h : i = 0) :
    x.extractLsb' i n = x := by
  rw [h, BitVec.extractLsb'_eq_self]

-- FIPS 197 maps row r of column c to byte 4*c + r. Byte zero is least significant.
private def readByte (x : Block) (i : Nat) : Byte := x.extractLsb' (8 * i) 8

/-- AESE with a zero round key. -/
def subShift (x : Block) : Block :=
  let s := fun i => sbox (readByte x i)
  pack (pack (s 0) (s 5) (s 10) (s 15)) (pack (s 4) (s 9) (s 14) (s 3))
       (pack (s 8) (s 13) (s 2) (s 7)) (pack (s 12) (s 1) (s 6) (s 11))

/-- AESD with a zero round key. -/
def invSubShift (x : Block) : Block :=
  let s := fun i => invSbox (readByte x i)
  pack (pack (s 0) (s 13) (s 10) (s 7)) (pack (s 4) (s 1) (s 14) (s 11))
       (pack (s 8) (s 5) (s 2) (s 15)) (pack (s 12) (s 9) (s 6) (s 3))

@[simp] theorem invSubShift_subShift (x : Block) : invSubShift (subShift x) = x := by
  simp (disch := decide) only [invSubShift, subShift, readByte, pack, Nat.reduceMul,
    BitVec.extractLsb'_append_eq_of_le, BitVec.extractLsb'_append_eq_of_add_le,
    extract_self, invSbox_sbox]
  simp (disch := decide) only [BitVec.extractLsb'_append_extractLsb'_eq_extractLsb',
    BitVec.extractLsb'_eq_self]

@[simp] theorem subShift_invSubShift (x : Block) : subShift (invSubShift x) = x := by
  simp (disch := decide) only [subShift, invSubShift, readByte, pack, Nat.reduceMul,
    BitVec.extractLsb'_append_eq_of_le, BitVec.extractLsb'_append_eq_of_add_le,
    extract_self, sbox_invSbox]
  simp (disch := decide) only [BitVec.extractLsb'_append_extractLsb'_eq_extractLsb',
    BitVec.extractLsb'_eq_self]

private theorem xtime_xor (x y : Byte) : xtime (x ^^^ y) = xtime x ^^^ xtime y := by
  unfold xtime
  rw [BitVec.shiftLeft_xor_distrib, BitVec.msb_xor]
  rw [show ∀ a b c d : Byte, a ^^^ b ^^^ (c ^^^ d) = a ^^^ c ^^^ (b ^^^ d) by
    intros
    ac_rfl]
  cases x.msb <;> cases y.msb <;> rfl

private theorem xor_left_comm (x y z : Byte) :
    x ^^^ (y ^^^ z) = y ^^^ (x ^^^ z) := by ac_rfl

private theorem xor_cancel (x y : Byte) : x ^^^ (x ^^^ y) = y := by
  rw [← BitVec.xor_assoc, BitVec.xor_self, BitVec.zero_xor]

-- The first row of the AES matrix has coefficients 02, 03, 01, 01.
-- Squaring the matrix gives 05, 00, 04, 00 and its cyclic shifts.
private def row (a b c d : Byte) := xtime (a ^^^ b) ^^^ b ^^^ c ^^^ d
private def squareRow (a c : Byte) := a ^^^ xtime (xtime (a ^^^ c))

private theorem row_row (a b c d : Byte) :
    row (row a b c d) (row b c d a) (row c d a b) (row d a b c) = squareRow a c := by
  simp only [row, squareRow, xtime_xor, BitVec.xor_comm, BitVec.xor_assoc, xor_left_comm,
    xor_cancel]

private theorem squareRow_squareRow (a c : Byte) :
    squareRow (squareRow a c) (squareRow c a) = a := by
  simp only [squareRow, xtime_xor, BitVec.xor_comm, BitVec.xor_assoc, xor_left_comm,
    BitVec.xor_self, BitVec.zero_xor, BitVec.xor_zero]

private def mapRow (f : Byte → Byte → Byte → Byte → Byte) (x : Column) : Column :=
  let a := x.extractLsb' 0 8
  let b := x.extractLsb' 8 8
  let c := x.extractLsb' 16 8
  let d := x.extractLsb' 24 8
  pack (f a b c d) (f b c d a) (f c d a b) (f d a b c)

private def columns (f : Column → Column) (x : Block) : Block :=
  pack (f (x.extractLsb' 0 32)) (f (x.extractLsb' 32 32))
       (f (x.extractLsb' 64 32)) (f (x.extractLsb' 96 32))

/-- AES MixColumns (AESMC), independently on four columns. -/
def mix (x : Block) : Block := columns (mapRow row) x

private def square := columns (mapRow (fun a _ c _ => squareRow a c))

/-- AES InvMixColumns (AESIMC). The matrix has order four, so its cube is its inverse. -/
def invMix (x : Block) : Block := mix (mix (mix x))

private theorem row_xor (a b c d e f g h : Byte) :
    row (a ^^^ e) (b ^^^ f) (c ^^^ g) (d ^^^ h) = row a b c d ^^^ row e f g h := by
  simp only [row, xtime_xor]
  ac_rfl

private theorem pack_xor {n : Nat} (a b c d e f g h : BitVec n) :
    pack (a ^^^ e) (b ^^^ f) (c ^^^ g) (d ^^^ h) = pack a b c d ^^^ pack e f g h := by
  simp only [pack, BitVec.xor_append]

theorem mix_xor (x y : Block) : mix (x ^^^ y) = mix x ^^^ mix y := by
  simp only [mix, columns, mapRow, BitVec.extractLsb'_xor, row_xor, pack_xor]

theorem invMix_xor (x y : Block) : invMix (x ^^^ y) = invMix x ^^^ invMix y := by
  simp only [invMix, mix_xor]

private theorem mix_mix (x : Block) : mix (mix x) = square x := by
  simp (disch := decide) only [mix, square, columns, mapRow, pack,
    BitVec.extractLsb'_append_eq_of_le, BitVec.extractLsb'_append_eq_of_add_le, extract_self, row_row]

private theorem square_square (x : Block) : square (square x) = x := by
  simp (disch := decide) only [square, columns, mapRow, pack, BitVec.extractLsb'_append_eq_of_le,
    BitVec.extractLsb'_append_eq_of_add_le, extract_self, squareRow_squareRow]
  simp (disch := decide) only [BitVec.extractLsb'_append_extractLsb'_eq_extractLsb',
    BitVec.extractLsb'_eq_self]

@[simp] theorem invMix_mix (x : Block) : invMix (mix x) = x := by
  unfold invMix
  rw [mix_mix, mix_mix, square_square]

@[simp] theorem mix_invMix (x : Block) : mix (invMix x) = x :=
  invMix_mix x

-- NIST AES_Core128.pdf, first block of ECB-AES128 encryption, round 1.
-- The hex literals below list the most significant byte first.
example : subShift 0x16585c7a996bca42304dee06f4abbf40 =
    0xeee308da04624a2cbf6a746f477f2809 := by decide +kernel

example : mix 0xeee308da04624a2cbf6a746f477f2809 =
    0x59261aba54ae1ae0ca158697c2169f52 := by decide +kernel

end Areion
