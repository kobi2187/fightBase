// The engine database (engine/fightbase.sqlite) and the rules compiled to JavaScript
// (engine/fightbase_engine.js) agree: at a sample of positions of every setup, the matrix-game
// value the JavaScript rules compute from the stored values reproduces the stored value.
// With a tablebase directory (from `fightsolve deep`, e.g. docs/playbook/tablebase), the
// flee-allowed setups with a normal opponent are also checked move by move against it.
// Run: node tests/engine/check_engine.js [tablebaseDir] [database]   (Node 22+)
const fs = require('fs'), path = require('path'), vm = require('vm');
const { DatabaseSync } = require('node:sqlite');
const root = path.resolve(__dirname, '../..');
global.window = global;
vm.runInThisContext(fs.readFileSync(path.join(root, 'engine/fightbase_engine.js'), 'utf8'));
const db = new DatabaseSync(process.argv[3] || path.join(root, 'engine/fightbase.sqlite'), { readOnly: true });
const rank = ms => [...ms].sort((x, y) => Math.abs(y.expected - x.expected) > 1e-6 ? y.expected - x.expected
  : Math.abs(y.guaranteed - x.guaranteed) > 1e-6 ? y.guaranteed - x.guaranteed : 0);
let failed = 0;
for (const s of db.prepare('SELECT id, key, doc FROM setups ORDER BY id').all()) {
  const doc = JSON.parse(s.doc);
  doc.values = db.prepare('SELECT code, value FROM vals WHERE setup = ?').all(s.id).map(r => [r.code, r.value / 1e6]);
  const info = JSON.parse(fbLoad(JSON.stringify(doc)));
  if (info.error) { console.log(`FAIL ${s.key}: ${info.error}`); failed++; continue; }
  let worst = 0;
  const step = Math.max(1, Math.floor(doc.values.length / 60));
  for (let k = 0; k < doc.values.length; k += step) {
    const [code, v] = doc.values[k];
    worst = Math.max(worst, Math.abs(JSON.parse(fbAnalyse(code)).matrixValue - v));
  }
  const ok = worst < 1e-5;
  if (!ok) failed++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${s.key}: ${doc.values.length} positions, max |engine - solver| = ${worst.toExponential(1)}`);
  const m = /^(\w+)\|(\w+)\|h1\.00\|s1\.00\|flee$/.exec(s.key);
  const tbFile = m && process.argv[2] && path.join(process.argv[2], `${m[1]}-vs-${m[2]}.json`);
  if (tbFile && fs.existsSync(tbFile)) {
    const tb = JSON.parse(fs.readFileSync(tbFile, 'utf8'));
    const n = doc.damageLevels * 12, fe = (d, c, l, g) => ((d * 3 + c) * 2 + l) * 2 + g;
    let scoreErr = 0, bestDiff = 0;
    for (const r of tb.rows) {
      const code = (r[0] * n + fe(r[1], r[2], r[3], r[4])) * n + fe(r[5], r[6], r[7], r[8]);
      const a = JSON.parse(fbAnalyse(code));
      const by = Object.fromEntries(a.A.moves.map(x => [x.action, x.expected]));
      scoreErr = Math.max(scoreErr, Math.abs(a.value - r[9]));
      for (let t = 10; t + 1 < r.length; t += 2) scoreErr = Math.max(scoreErr, Math.abs(by[tb.actions[r[t]]] - r[t + 1]));
      if (rank(a.A.moves)[0].action !== tb.actions[r[10]]) bestDiff++;
    }
    const tok = scoreErr < 1e-4 && bestDiff === 0;
    if (!tok) failed++;
    console.log(`${tok ? 'ok  ' : 'FAIL'} ${s.key}: vs tablebase, ${tb.rows.length} positions, max score difference ` +
      `${scoreErr.toExponential(1)}, different best move at ${bestDiff}`);
  }
}
process.exit(failed ? 1 : 0);
