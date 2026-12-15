;; Areion, ePrint 2023/794, sections 2 and 3. Requires standard Wasm SIMD.
;; All input bytes are loaded before writing. There is no reserved memory.
;; S-box swizzles use register constants with no input-dependent memory
;; addresses. Wasm engines do not promise constant time.
(module
  (memory (export "memory") 1)

  ;; Arithmetic on sixteen independent bytes modulo x^8+x^4+x^3+x+1.
  (func $xtime (param $a v128) (result v128)
    (v128.xor (i8x16.shl (local.get $a) (i32.const 1))
      (v128.and (i8x16.shr_s (local.get $a) (i32.const 7))
                (i8x16.splat (i32.const 0x1b)))))

  ;; Represent an AES byte as a*z+b over GF(16), packed as high/low nibbles.
  ;; The GF(16) generator g = 0x5c satisfies g^4+g+1 = 0 in the AES field.
  ;; z = 0xa2 satisfies z^2+z+g^3 = 0. The basis changes are binary linear,
  ;; so XOR the images of the two nibbles, folding any affine offset into lo.
  (func $basis (param $x v128) (param $lo v128) (param $hi v128) (result v128)
    (v128.xor
      (i8x16.swizzle (local.get $lo) (v128.and (local.get $x) (i8x16.splat (i32.const 15))))
      (i8x16.swizzle (local.get $hi) (i8x16.shr_u (local.get $x) (i32.const 4)))))

  ;; Log base g. log(0) = 64 is a sentinel.
  (func $log (param $x v128) (result v128)
    (i8x16.swizzle (v128.const i8x16 64 0 1 4 2 8 5 10 3 14 9 7 6 13 11 12) (local.get $x)))

  ;; Multiply via the sum of logs. For sums 0..29, unsigned min with
  ;; (sum - 15) mod 256 reduces modulo 15. Sentinel sums stay >= 16,
  ;; so the swizzle returns zero. The table can include a linear output map.
  (func $product (param $exp v128) (param $x v128) (param $y v128) (result v128)
    (local $sum v128)
    (local.set $sum (i8x16.add (local.get $x) (local.get $y)))
    (i8x16.swizzle (local.get $exp)
      (i8x16.min_u (local.get $sum) (i8x16.sub (local.get $sum) (i8x16.splat (i32.const 15))))))

  ;; (a*z+b)^-1 = (a*z+t)/N, t = a+b, N = g^3*a^2 + b*t.
  ;; For zero both numerator logs are sentinels, giving AES inverse(0) = 0.
  (func $reciprocal (param $x v128) (param $az v128) (param $t v128) (result v128)
    (local $a v128) (local $b v128) (local $logt v128) (local $norm v128) (local $inv v128)
    (local.set $a (i8x16.shr_u (local.get $x) (i32.const 4)))
    (local.set $b (v128.and (local.get $x) (i8x16.splat (i32.const 15))))
    (local.set $logt (call $log (v128.xor (local.get $a) (local.get $b))))
    (local.set $norm (v128.xor
      (i8x16.swizzle (v128.const i8x16 0 8 6 14 11 3 13 5 10 2 12 4 1 9 7 15) (local.get $a))
      (call $product (v128.const i8x16 1 2 4 8 3 6 12 11 5 10 7 14 15 13 9 1)
        (call $log (local.get $b)) (local.get $logt))))
    ;; 15 - log(N) when N != 0.
    (local.set $inv (i8x16.swizzle
      (v128.const i8x16 0 15 14 11 13 7 10 5 12 1 6 8 9 2 4 3) (local.get $norm)))
    (v128.xor
      (call $product (local.get $az) (call $log (local.get $a)) (local.get $inv))
      (call $product (local.get $t) (local.get $logt) (local.get $inv))))

  ;; F1 = AES ShiftRows after SubBytes. The output tables map g^i*z and
  ;; g^i back to AES bytes with the linear part of the AES affine map.
  (func $f1 (param $x v128) (result v128)
    (local.set $x (call $basis (local.get $x)
      (v128.const i8x16 0x00 0x01 0x20 0x21 0x46 0x47 0x66 0x67 0x4c 0x4d 0x6c 0x6d 0x0a 0x0b 0x2a 0x2b)
      (v128.const i8x16 0x00 0x3c 0xd5 0xe9 0x34 0x08 0xe1 0xdd 0xe5 0xd9 0x30 0x0c 0xd1 0xed 0x04 0x38)))
    (local.set $x (v128.xor (i8x16.splat (i32.const 0x63)) (call $reciprocal (local.get $x)
      (v128.const i8x16 0x52 0x3e 0x65 0x60 0x6c 0x5b 0x05 0x0c 0x37 0x5e 0x09 0x3b 0x69 0x57 0x32 0x52)
      (v128.const i8x16 0x1f 0xb2 0xab 0x36 0xad 0x19 0x9d 0x9b 0xb4 0x84 0x06 0x2f 0x30 0x82 0x29 0x1f))))
    (i8x16.shuffle 0 5 10 15 4 9 14 3 8 13 2 7 12 1 6 11 (local.get $x) (local.get $x)))

  ;; The inverse affine map is folded into the input tables instead.
  (func $unf1 (param $x v128) (result v128)
    (local.set $x (i8x16.shuffle 0 13 10 7 4 1 14 11 8 5 2 15 12 9 6 3 (local.get $x) (local.get $x)))
    (local.set $x (call $basis (local.get $x)
      (v128.const i8x16 0x47 0x1f 0xd8 0x80 0xdf 0x87 0x40 0x18 0x6f 0x37 0xf0 0xa8 0xf7 0xaf 0x68 0x30)
      (v128.const i8x16 0x00 0x76 0x79 0x0f 0xf9 0x8f 0x80 0xf6 0x92 0xe4 0xeb 0x9d 0x6b 0x1d 0x12 0x64)))
    (call $reciprocal (local.get $x)
      (v128.const i8x16 0xa2 0x02 0xb8 0xdb 0xa0 0xba 0x63 0x7b 0x1a 0xd9 0x18 0x61 0xc3 0xc1 0x79 0xa2)
      (v128.const i8x16 0x01 0x5c 0xe0 0x50 0x5d 0xbc 0xb0 0x0d 0xe1 0x0c 0xbd 0xec 0xed 0xb1 0x51 0x01)))

  ;; Rotate each 4-byte AES column by two rows.
  (func $half (param $x v128) (result v128)
    (i8x16.shuffle 2 3 0 1 6 7 4 5 10 11 8 9 14 15 12 13 (local.get $x) (local.get $x)))

  ;; MixColumns row 0 is b + (c+d) + 2(a+b). The other rows are cyclic.
  (func $mix (param $x v128) (result v128)
    (local $next v128) (local $pair v128)
    (local.set $next (i8x16.shuffle 1 2 3 0 5 6 7 4 9 10 11 8 13 14 15 12 (local.get $x) (local.get $x)))
    (local.set $pair (v128.xor (local.get $x) (local.get $next)))
    (v128.xor (local.get $next) (v128.xor (call $half (local.get $pair)) (call $xtime (local.get $pair)))))

  (func $unmix (param $x v128) (result v128)
    (call $mix (v128.xor (local.get $x)
      (call $xtime (call $xtime (v128.xor (local.get $x) (call $half (local.get $x))))))))

  ;; Table 1, low 64 bits first. The round index is public.
  (func $rc (param $r i32) (result v128)
    (if (i32.eq (local.get $r) (i32.const 0)) (then (return (v128.const i64x2 0x13198a2e03707344 0x243f6a8885a308d3))))
    (if (i32.eq (local.get $r) (i32.const 1)) (then (return (v128.const i64x2 0x082efa98ec4e6c89 0xa4093822299f31d0))))
    (if (i32.eq (local.get $r) (i32.const 2)) (then (return (v128.const i64x2 0xbe5466cf34e90c6c 0x452821e638d01377))))
    (if (i32.eq (local.get $r) (i32.const 3)) (then (return (v128.const i64x2 0x3f84d5b5b5470917 0xc0ac29b7c97c50dd))))
    (if (i32.eq (local.get $r) (i32.const 4)) (then (return (v128.const i64x2 0xd1310ba698dfb5ac 0x9216d5d98979fb1b))))
    (if (i32.eq (local.get $r) (i32.const 5)) (then (return (v128.const i64x2 0xb8e1afed6a267e96 0x2ffd72dbd01adfb7))))
    (if (i32.eq (local.get $r) (i32.const 6)) (then (return (v128.const i64x2 0x24a19947b3916cf7 0xba7c9045f12c7f99))))
    (if (i32.eq (local.get $r) (i32.const 7)) (then (return (v128.const i64x2 0x36920d871574e690 0x801f2e2858efc166))))
    (if (i32.eq (local.get $r) (i32.const 8)) (then (return (v128.const i64x2 0x0d95748f728eb658 0xa458fea3f4933d7e))))
    (if (i32.eq (local.get $r) (i32.const 9)) (then (return (v128.const i64x2 0x7b54a41dc25a59b5 0x718bcd5882154aee))))
    (if (i32.eq (local.get $r) (i32.const 10)) (then (return (v128.const i64x2 0xc5d1b023286085f0 0x9c30d5392af26013))))
    (if (i32.eq (local.get $r) (i32.const 11)) (then (return (v128.const i64x2 0x8e79dcb0603a180e 0xca417918b8db38ef))))
    (if (i32.eq (local.get $r) (i32.const 12)) (then (return (v128.const i64x2 0xd71577c1bd314b27 0x6c9e0e8bb01e8a3e))))
    (if (i32.eq (local.get $r) (i32.const 13)) (then (return (v128.const i64x2 0xe65525f3aa55ab94 0x78af2fda55605c60))))
    (if (i32.eq (local.get $r) (i32.const 14)) (then (return (v128.const i64x2 0x55ca396a2aab10b6 0x5748986263e81440))))
    unreachable)

  ;; F2 from u = F1(a). Both directions already have u.
  (func $f2from (param $u v128) (param $k v128) (result v128)
    (call $mix (call $f1 (v128.xor (call $mix (local.get $u)) (local.get $k)))))

  (func $p256 (param $out i32) (param $in i32) (param $reverse i32)
    (local $a v128) (local $b v128) (local $u v128) (local $k v128) (local $i i32)
    (local.set $a (v128.load align=1 (local.get $in)))
    (local.set $b (v128.load offset=16 align=1 (local.get $in)))
    (loop $round
      (local.set $k (call $rc (select (i32.sub (i32.const 9) (local.get $i)) (local.get $i) (local.get $reverse))))
      (if (local.get $reverse)
        (then
          (local.set $u (local.get $b))
          (local.set $b (v128.xor (local.get $a) (call $f2from (local.get $u) (local.get $k))))
          (local.set $a (call $unf1 (local.get $u))))
        (else
          (local.set $u (call $f1 (local.get $a)))
          (local.set $a (v128.xor (local.get $b) (call $f2from (local.get $u) (local.get $k))))
          (local.set $b (local.get $u))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $round (i32.lt_u (local.get $i) (i32.const 10))))
    (v128.store align=1 (local.get $out) (local.get $a))
    (v128.store offset=16 align=1 (local.get $out) (local.get $b)))

  (func $p512 (param $out i32) (param $in i32) (param $reverse i32)
    (local $a v128) (local $b v128) (local $c v128) (local $d v128)
    (local $u v128) (local $v v128) (local $k v128) (local $i i32)
    (local.set $a (v128.load align=1 (local.get $in)))
    (local.set $b (v128.load offset=16 align=1 (local.get $in)))
    (local.set $c (v128.load offset=32 align=1 (local.get $in)))
    (local.set $d (v128.load offset=48 align=1 (local.get $in)))
    (loop $round
      (local.set $k (call $rc (select (i32.sub (i32.const 14) (local.get $i)) (local.get $i) (local.get $reverse))))
      ;; u = F1(a), v = F1(c) at the start of the forward round.
      (if (local.get $reverse)
        (then
          (local.set $u (local.get $d))
          (local.set $v (v128.xor (call $unf1 (call $unmix (local.get $b))) (local.get $k)))
          (local.set $d (v128.xor (local.get $c) (call $mix (local.get $v))))
          (local.set $c (call $unf1 (local.get $v)))
          (local.set $b (v128.xor (local.get $a) (call $mix (local.get $u))))
          (local.set $a (call $unf1 (local.get $u))))
        (else
          (local.set $u (call $f1 (local.get $a)))
          (local.set $v (call $f1 (local.get $c)))
          (local.set $a (v128.xor (local.get $b) (call $mix (local.get $u))))
          (local.set $b (call $mix (call $f1 (v128.xor (local.get $v) (local.get $k)))))
          (local.set $c (v128.xor (local.get $d) (call $mix (local.get $v))))
          (local.set $d (local.get $u))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $round (i32.lt_u (local.get $i) (i32.const 15))))
    (v128.store align=1 (local.get $out) (local.get $a))
    (v128.store offset=16 align=1 (local.get $out) (local.get $b))
    (v128.store offset=32 align=1 (local.get $out) (local.get $c))
    (v128.store offset=48 align=1 (local.get $out) (local.get $d)))

  (func (export "areion256") (param i32 i32)
    (call $p256 (local.get 0) (local.get 1) (i32.const 0)))
  (func (export "areion256_inverse") (param i32 i32)
    (call $p256 (local.get 0) (local.get 1) (i32.const 1)))
  (func (export "areion512") (param i32 i32)
    (call $p512 (local.get 0) (local.get 1) (i32.const 0)))
  (func (export "areion512_inverse") (param i32 i32)
    (call $p512 (local.get 0) (local.get 1) (i32.const 1))))
