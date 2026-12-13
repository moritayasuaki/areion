;; Areion, ePrint 2023/794, sections 2 and 3. Requires standard Wasm SIMD.
;; All input bytes are loaded before writing. There is no reserved memory.
;; The S-box avoids indexed tables, but engines do not promise constant time.
(module
  (memory (export "memory") 1)

  ;; Arithmetic on sixteen independent bytes modulo x^8+x^4+x^3+x+1.
  (func $xtime (param $a v128) (result v128)
    (v128.xor (i8x16.shl (local.get $a) (i32.const 1))
      (v128.and (i8x16.shr_s (local.get $a) (i32.const 7))
                (i8x16.splat (i32.const 0x1b)))))

  (func $mul (param $a v128) (param $b v128) (result v128)
    (local $z v128) (local $n i32)
    (local.set $n (i32.const 8))
    (loop $bit
      ;; Expand each low bit to a full byte mask.
      (local.set $z (v128.xor (local.get $z)
        (v128.and (local.get $a)
          (i8x16.shr_s (i8x16.shl (local.get $b) (i32.const 7)) (i32.const 7)))))
      (local.set $a (call $xtime (local.get $a)))
      (local.set $b (i8x16.shr_u (local.get $b) (i32.const 1)))
      (br_if $bit (local.tee $n (i32.sub (local.get $n) (i32.const 1)))))
    (local.get $z))

  (func $square (param $x v128) (result v128)
    (call $mul (local.get $x) (local.get $x)))

  ;; x^254 is the multiplicative inverse for x != 0, and maps 0 to 0.
  (func $reciprocal (param $x v128) (result v128)
    (local $x2 v128) (local $x3 v128) (local $x12 v128) (local $x15 v128)
    (local.set $x2 (call $square (local.get $x)))
    (local.set $x3 (call $mul (local.get $x2) (local.get $x)))
    (local.set $x12 (call $square (call $square (local.get $x3))))
    (local.set $x15 (call $mul (local.get $x12) (local.get $x3)))
    (call $mul (local.get $x2) (call $mul (local.get $x12)
      (call $square (call $square (call $square (call $square (local.get $x15))))))))

  (func $rol (param $x v128) (param $n i32) (result v128)
    (v128.or (i8x16.shl (local.get $x) (local.get $n))
             (i8x16.shr_u (local.get $x) (i32.sub (i32.const 8) (local.get $n)))))

  ;; F1 = AES ShiftRows after SubBytes.
  (func $f1 (param $x v128) (result v128)
    (local.set $x (call $reciprocal (local.get $x)))
    (local.set $x (v128.xor
      (v128.xor (local.get $x) (i8x16.splat (i32.const 0x63)))
      (v128.xor
        (v128.xor (call $rol (local.get $x) (i32.const 1)) (call $rol (local.get $x) (i32.const 2)))
        (v128.xor (call $rol (local.get $x) (i32.const 3)) (call $rol (local.get $x) (i32.const 4))))))
    (i8x16.shuffle 0 5 10 15 4 9 14 3 8 13 2 7 12 1 6 11 (local.get $x) (local.get $x)))

  (func $unf1 (param $x v128) (result v128)
    (local.set $x (i8x16.shuffle 0 13 10 7 4 1 14 11 8 5 2 15 12 9 6 3 (local.get $x) (local.get $x)))
    (call $reciprocal (v128.xor
      (v128.xor (call $rol (local.get $x) (i32.const 1)) (call $rol (local.get $x) (i32.const 3)))
      (v128.xor (call $rol (local.get $x) (i32.const 6)) (i8x16.splat (i32.const 5))))))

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
