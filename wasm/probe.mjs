#!/usr/bin/env node
import { readFileSync } from 'node:fs';

const width = process.argv[2];
if (process.argv.length !== 3 || !['256', '512'].includes(width)) {
  console.error('Expected 256 or 512');
  process.exit(1);
}
const bytes = readFileSync(new URL('../build/areion.wasm', import.meta.url));
const { instance } = await WebAssembly.instantiate(bytes);
const permute = instance.exports['areion' + width];

// Measure the host-to-Wasm call and a dependent permutation in linear memory.
function chain(n) {
  for (let i = 0; i < n; i++) permute(0, 0);
}
chain(1024);
const calls = 4096;
const start = process.hrtime.bigint();
chain(calls);
const elapsed = process.hrtime.bigint() - start;
console.log(calls, elapsed.toString());
