// The committed Engine-tab files agree with each other: at a sample of positions of every matchup, the
// rules compiled to JavaScript (engine/fightbase_engine.js) reproduce the solved value stored in the
// values file as the value of the position's matrix game. Run: node tests/engine/check_engine.js
const fs = require('fs'), path = require('path'), vm = require('vm');
const root = path.resolve(__dirname, '../..');
global.window = global;
vm.runInThisContext(fs.readFileSync(path.join(root, 'engine/fightbase_engine.js'), 'utf8'));
let failed = 0;
for (const f of fs.readdirSync(path.join(root, 'engine/values')).filter(f => f.endsWith('.js'))) {
  vm.runInThisContext(fs.readFileSync(path.join(root, 'engine/values', f), 'utf8'));
  const key = f.replace(/\.js$/, ''), doc = window.fbValues[key];
  const info = JSON.parse(fbLoad(JSON.stringify(doc)));
  if (info.error) { console.log(`FAIL ${key}: ${info.error}`); failed++; continue; }
  let worst = 0;
  const step = Math.max(1, Math.floor(doc.values.length / 150));
  for (let k = 0; k < doc.values.length; k += step) {
    const [code, v] = doc.values[k];
    const a = JSON.parse(fbAnalyse(code));
    worst = Math.max(worst, Math.abs(a.matrixValue - v));
  }
  const ok = worst < 1e-5;
  if (!ok) failed++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${key}: ${doc.values.length} positions, max |engine - solver| = ${worst.toExponential(1)}`);
}
process.exit(failed ? 1 : 0);
