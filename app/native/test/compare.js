// Checks the browser's and Android's copies of the chain give the same sound as the C one (mic_chain.h).
//   gcc -O2 run_c.c -lm -o run_c && ./run_c > c.txt
//   node compare.js c.txt                       (the browser's copy)
//   node compare.js c.txt java.txt              (Android's copy: java -cp . RunJava < c.txt > java.txt)
const fs = require('fs');
const path = require('path');
const { MicChain } = require(path.join(__dirname, '../../web/noise/voice-worklet.js'));
const rows = fs.readFileSync(process.argv[2], 'utf8').trim().split('\n').map(l => l.split(' ').map(Number));
let other;
if (process.argv[3]) {
  other = fs.readFileSync(process.argv[3], 'utf8').trim().split('\n').map(Number);
} else {
  const chain = new MicChain(48000, 1, { boost: 2, level: true, comp: true });
  const input = Float32Array.from(rows.map(r => r[0]));
  const out = new Float32Array(input.length);
  for (let i = 0; i < input.length; i += 128) chain.process(input.subarray(i, i + 128), out.subarray(i, i + 128));
  other = Array.from(out);
}
if (other.length !== rows.length) throw new Error(`Expected ${rows.length} samples, got ${other.length}`);
let worst = 0, at = 0;
for (let i = 0; i < rows.length; i++) {
  const d = Math.abs(rows[i][1] - other[i]);
  if (!Number.isFinite(d)) throw new Error(`Invalid audio at sample ${i}`);
  if (d > worst) { worst = d; at = i; }
}
console.log(`largest difference ${(20 * Math.log10(worst + 1e-12)).toFixed(1)} dBFS at sample ${at}`);
process.exit(worst < 1e-3 ? 0 : 1);
