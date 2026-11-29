// The committed Engine-tab files agree with each other: at a sample of positions of every matchup, the
// rules compiled to JavaScript (engine/fightbase_engine.js) reproduce the solved value stored in the
// values file as the value of the position's matrix game.
// With a tablebase directory (from `fightsolve deep`, e.g. docs/playbook/tablebase), it also checks that the
// engine's move scores and best move match the deep-solved tablebase at every position.
// Run: node tests/engine/check_engine.js [tablebaseDir]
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
  const tbFile = process.argv[2] && path.join(process.argv[2], key + '.json');
  if (tbFile && fs.existsSync(tbFile)) {
    // Same ranking as the solver and the viewer: expected, then guaranteed, ties within 1e-6.
    const rank = ms => [...ms].sort((x, y) => Math.abs(y.expected - x.expected) > 1e-6 ? y.expected - x.expected
      : Math.abs(y.guaranteed - x.guaranteed) > 1e-6 ? y.guaranteed - x.guaranteed : 0);
    const tb = JSON.parse(fs.readFileSync(tbFile, 'utf8'));
    const n = doc.damageLevels * 12, fe = (d, c, l, g) => ((d * 3 + c) * 2 + l) * 2 + g;
    let scoreErr = 0, bestDiff = 0;
    for (const r of tb.rows) {
      const code = (r[0] * n + fe(r[1], r[2], r[3], r[4])) * n + fe(r[5], r[6], r[7], r[8]);
      const a = JSON.parse(fbAnalyse(code));
      const by = Object.fromEntries(a.A.moves.map(m => [m.action, m.expected]));
      scoreErr = Math.max(scoreErr, Math.abs(a.value - r[9]));
      for (let t = 10; t + 1 < r.length; t += 2) scoreErr = Math.max(scoreErr, Math.abs(by[tb.actions[r[t]]] - r[t + 1]));
      if (rank(a.A.moves)[0].action !== tb.actions[r[10]]) bestDiff++;
    }
    const tok = scoreErr < 1e-4 && bestDiff === 0;
    if (!tok) failed++;
    console.log(`${tok ? 'ok  ' : 'FAIL'} ${key}: vs tablebase, ${tb.rows.length} positions, max score difference ` +
      `${scoreErr.toExponential(1)}, different best move at ${bestDiff}`);
  }
}
process.exit(failed ? 1 : 0);
