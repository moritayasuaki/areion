// Compare two Wasm builds, with the previous implementation first.
//   git show 4ebeb40:wasm/areion.wat > build/baseline.wat
//   wat2wasm build/baseline.wat -o build/baseline.wasm
//   node wasm/compare.mjs build/baseline.wasm build/areion.wasm
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

if (process.argv.length !== 4) {
  console.error('Usage: node wasm/compare.mjs baseline.wasm candidate.wasm');
  process.exit(1);
}

const modules = process.argv.slice(2).map(path => {
  const module = new WebAssembly.Module(readFileSync(path));
  return new WebAssembly.Instance(module).exports;
});
const memory = modules.map(m => Buffer.from(m.memory.buffer));
const checks = 2048;
const warmup = 4096;
const calls = 16384;
const pairs = 10;

// Deterministic test data, including unaligned and overlapping buffers.
let seed = 1234;
function byte() {
  seed ^= seed << 13;
  seed ^= seed >>> 17;
  seed ^= seed << 5;
  return seed & 255;
}

function verify(name, size) {
  for (let i = 0; i < checks; i++) {
    const src = i % 2 ? byte() : memory[0].length - size - byte();
    const dst = byte();
    for (let j = 0; j < size; j++) memory[0][src + j] = byte();
    memory[1].set(memory[0]);
    for (const m of modules) m[name](dst, src);
    assert.ok(memory[0].equals(memory[1]), name + ' disagreed at case ' + i);
  }
}

function time(permute, n) {
  const start = process.hrtime.bigint();
  for (let i = 0; i < n; i++) permute(0, 0);
  return Number(process.hrtime.bigint() - start) / n;
}

function median(samples) {
  const sorted = [...samples].sort((a, b) => a - b);
  const mid = sorted.length >> 1;
  return (sorted[mid - 1] + sorted[mid]) / 2;
}

for (const size of [32, 64]) {
  for (const suffix of ['', '_inverse']) {
    const name = 'areion' + size * 8 + suffix;
    verify(name, size);
    for (const m of modules) time(m[name], warmup);
    const samples = [[], []];
    for (let pair = 0; pair < pairs; pair++) {
      // Alternate order to reduce drift. Check the final states outside timing.
      for (const i of pair % 2 ? [1, 0] : [0, 1]) {
        samples[i].push(time(modules[i][name], calls));
      }
      assert.ok(memory[0].equals(memory[1]), name + ' disagreed at pair ' + pair);
    }
    const ratios = samples[0].map((ns, i) => ns / samples[1][i]);
    console.log(JSON.stringify({
      node: process.version, platform: process.platform, arch: process.arch,
      name, checks, warmup, calls, pairs, baseline_ns: samples[0], candidate_ns: samples[1],
      baseline_median_ns: median(samples[0]), candidate_median_ns: median(samples[1]),
      paired_speedup: median(ratios), wins: ratios.filter(x => x > 1).length,
    }));
  }
}
