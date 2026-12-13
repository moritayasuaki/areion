import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const module = new WebAssembly.Module(readFileSync(process.argv[2] ?? 'build/areion.wasm'));
assert.deepEqual(WebAssembly.Module.imports(module), []);
const wasm = new WebAssembly.Instance(module).exports;
const memory = Buffer.from(wasm.memory.buffer);

// draft-sakemi-areion-01, B.1 and B.2. Inputs are all zero or counting from 0.
const vectors = [
  '2812a72465b26e9fca7583f6e4123aa1490e35e7d5203e4ba2e927b0482f4db8',
  '68845f132ee4616066c702d942a3b2c3a377f65b13bb05c7cd1fb29c89afa185',
  'b2adb04fa91f901559367122cb3c96a978cf3ee4b73c6a543fe6dc85779102e7' +
  'e3f5501016ceed1dd2c48d0bc212fb07ad168794bd96cff35909cdd8e2274928',
  'b690b88297ec470b07dda92b91959cff135e9ac5fc3dc9b647a43f4daa8da7a4' +
  'e0afbdd8e6e255c24527736b298bd61de460bab9ea7915c6d6ddbe05fe8dde40',
];

function check(name, input, output) {
  const src = 97;
  const expected = Buffer.alloc(memory.length);
  // Unaligned input, every overlap including in-place, plus disjoint ranges.
  for (let dst = src - input.length - 16; dst <= src + input.length + 16; ++dst) {
    memory.fill(0xa5);
    memory.set(input, src);
    expected.set(memory);
    expected.set(output, dst);
    wasm[name](dst, src);
    assert.ok(memory.equals(expected), name + ' failed at offset ' + (dst - src));
  }
}

for (const [i, hex] of vectors.entries()) {
  const output = Buffer.from(hex, 'hex');
  const input = Buffer.alloc(output.length);
  if (i % 2) for (let j = 0; j < input.length; ++j) input[j] = j;
  const name = 'areion' + output.length * 8;
  check(name, input, output);
  check(name + '_inverse', output, input);
}
console.log('Wasm SIMD vectors and buffer layouts passed.');
