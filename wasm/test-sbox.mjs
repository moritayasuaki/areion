// Check every byte in every lane against the AES field definition.
//   node wasm/test-sbox.mjs [wat2wasm]
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';

// Add test-only entry points in memory, preserving the public module's ABI.
const source = readFileSync(new URL('areion.wat', import.meta.url), 'utf8');
const wrappers = ['f1', 'unf1'].map(name =>
  `(func (export "${name}")
     (v128.store (i32.const 0) (call $${name} (v128.load (i32.const 0)))))`
);
// WABT versions on some Linux distributions reject "-o -".
writeFileSync('build/test-sbox.wat', source.slice(0, source.lastIndexOf(')')) + wrappers.join('\n') + ')');
execFileSync(process.argv[2] ?? 'wat2wasm', ['build/test-sbox.wat', '-o', 'build/test-sbox.wasm']);
const bytes = readFileSync('build/test-sbox.wasm');
const wasm = new WebAssembly.Instance(new WebAssembly.Module(bytes)).exports;
const lanes = Buffer.from(wasm.memory.buffer, 0, 16);

function multiply(a, b) {
  let product = 0;
  for (; b; b >>>= 1) {
    if (b & 1) product ^= a;
    a = (a << 1) ^ (a & 128 ? 0x11b : 0);
  }
  return product;
}

function substitute(x) {
  let y = 1;
  for (let i = 0; i < 254; i++) y = multiply(y, x);
  let result = y ^ 0x63;
  for (let i = 1; i < 5; i++) result ^= (y << i) | (y >>> (8 - i));
  return result & 255;
}

const sbox = Uint8Array.from({ length: 256 }, (_, i) => substitute(i));
const inverse = Uint8Array.from({ length: 256 }, (_, i) => sbox.indexOf(i));
for (let i = 0; i < 256; i++) {
  const input = Uint8Array.from({ length: 16 }, (_, j) => i + j);
  // ShiftRows advances by four bytes per row, the inverse retreats by four.
  for (const [name, table, stride] of [['f1', sbox, 5], ['unf1', inverse, 13]]) {
    lanes.set(input);
    wasm[name]();
    for (let j = 0; j < 16; j++) {
      const x = input[(stride * j) % 16];
      assert.equal(lanes[j], table[x], name + ' byte ' + x + ' lane ' + j);
    }
  }
}
console.log('Wasm AES substitutions and row shifts passed for every byte and lane.');
