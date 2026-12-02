## The solver's rules compiled to JavaScript for the 3D viewer's Engine tab.
##
## Build:  nimble engine   (writes engine/fightbase_engine.js and engine/values/*.js)
##
## The viewer loads a small values file written by `fightsolve engine` (the
## solved value of every position) and asks this module, position by position,
## for what the solver itself would compute there: the legal moves, the exact
## outcome distribution of every move pair (with what happened in each
## outcome), both fighters' equilibrium mixed strategies (one matrix game,
## solved exactly by the same LP code) and the score of each of your moves.
## Nothing is re-implemented, so the explorer and the solver cannot disagree.
##
## Exposed to JavaScript (JSON strings in, JSON strings out):
##   fbLoad(valuesJson)            -> summary
##   fbAnalyse(stateCode)          -> the position, its moves and both mixes
##   fbOutcomes(stateCode, a, b)   -> outcome distribution of one move pair

import std/[algorithm, json, math, strutils]
import solver/[core, params, rules, matrix_game]

type Engine = object
  loaded: bool
  p: Params
  d: Dims
  mode: Mode
  arsenal: array[Who, set[Action]]
  values: seq[float]       ## by encode(state); NaN where the file has none

var E: Engine

proc valueOf(code: int32): float =
  if code < 0: terminalValue(toTerminal(code))
  elif code < E.values.len and not E.values[code].isNaN: E.values[code]
  else: NaN

proc fighterJson(f: Fighter): JsonNode =
  %*{"dmg": f.dmg, "cond": ($f.cond)[1 .. ^1].toLowerAscii, "loaded": ($f.coil)[2 .. ^1].toLowerAscii,
     "legs": f.legs}

proc stateJson(code: int): JsonNode =
  let s = decodeState(code, E.d)
  %*{"code": code, "pos": s.pos.name, "A": fighterJson(s.f[wA]), "B": fighterJson(s.f[wB])}

proc tagNames(t: set[EventTag]): JsonNode =
  result = newJArray()
  for x in t: result.add %(($x)[2 .. ^1])

proc continuation(s: State, a, b: Action): float =
  for o in resolve(E.p, s, a, b, E.d, E.mode):
    result += o.p * valueOf(o.target)

proc beat(s: State, cont: float): float =
  let eps = E.p.stopChance
  eps * stopValue(E.p, s, E.mode) + (1.0 - eps) * cont

proc load(text: string): JsonNode =
  let j = parseJson(text)
  if j{"format"}.getStr != "fightbase-values-1":
    raise newException(ValueError, "not a FightBase values file (format " & j{"format"}.getStr & ")")
  if j{"model"}.getStr != modelVersion:
    raise newException(ValueError, "values file made with model '" & j{"model"}.getStr &
      "', these rules are model '" & modelVersion & "': regenerate it with fightsolve engine")
  # The file carries the parameters exactly as the solver used them (global
  # knobs already folded in by `effective`), so they are applied as they are.
  if j.hasKey("effectiveParams"):
    var p = defaultParams()
    p.applyJson(j["effectiveParams"])
    E.p = p
  else:
    E.p = effective(defaultParams())
  E.d = Dims(damageLevels: j["damageLevels"].getInt)
  E.mode = if j{"mode"}.getStr == "sport": mSport else: mSelfDefense
  if j.hasKey("arsenal"):
    # The move sets exactly as the solver used them (e.g. a cornered defender without Flee).
    for w in Who:
      var xs: set[Action]
      for a in j["arsenal"][$w]: xs.incl parseAction(a.getStr)
      E.arsenal[w] = xs
  else:
    E.arsenal = [findStyle(j["defender"].getStr).arsenal + CoreActions,
                 findStyle(j["attacker"].getStr).arsenal + CoreActions]
  E.values = newSeq[float](stateCount(E.d))
  for v in E.values.mitems: v = NaN
  # values: [[code, value], ...] for every reachable position
  for row in j["values"]:
    E.values[row[0].getInt] = row[1].getFloat
  E.loaded = true
  var starts = newJArray()
  for s in j{"starts"}: starts.add s
  %*{"ok": true, "defender": j["defender"], "attacker": j["attacker"],
     "damageLevels": E.d.damageLevels, "positions": j["values"].len, "starts": starts}

proc analyse(code: int): JsonNode =
  let s = decodeState(code, E.d)
  let la = legalActions(E.p, s, wA, E.arsenal[wA], E.d, E.mode)
  let lb = legalActions(E.p, s, wB, E.arsenal[wB], E.d, E.mode)
  let m = la.len
  let n = lb.len
  var M: Matrix
  for i in 0 ..< m:
    for j in 0 ..< n:
      M[i][j] = continuation(s, la[i], lb[j])
  let sol = solveMatrixGame(M, m, n)
  var aRows = newJArray()
  for i in 0 ..< m:
    var e = 0.0
    var worst = Inf
    var worstBy = 0
    for j in 0 ..< n:
      e += sol.y[j] * M[i][j]
      if M[i][j] < worst:
        worst = M[i][j]
        worstBy = j
    var row = newJArray()
    for j in 0 ..< n: row.add %(round(beat(s, M[i][j]) * 1e4) / 1e4)
    aRows.add %*{"action": la[i].name, "mix": sol.x[i], "expected": beat(s, e),
                 "guaranteed": beat(s, worst), "punishedBy": lb[worstBy].name, "vs": row}
  var bRows = newJArray()
  for j in 0 ..< n: bRows.add %*{"action": lb[j].name, "mix": sol.y[j]}
  result = stateJson(code)
  result["value"] = %valueOf(int32(code))
  result["matrixValue"] = %beat(s, sol.value)
  result["stopValue"] = %stopValue(E.p, s, E.mode)
  result["A"]["moves"] = aRows
  result["B"]["moves"] = bRows

proc outcomes(code: int, a, b: string): JsonNode =
  ## Distinct results (same next position and same events merged), most likely first.
  let s = decodeState(code, E.d)
  var merged: seq[Outcome]
  for o in resolve(E.p, s, parseAction(a), parseAction(b), E.d, E.mode, detailed = true):
    var found = false
    for m in merged.mitems:
      if m.target == o.target and m.tags == o.tags:
        m.p += o.p
        found = true
        break
    if not found: merged.add o
  merged.sort(proc(x, y: Outcome): int = cmp(y.p, x.p))
  result = newJArray()
  for o in merged:
    var r = %*{"p": o.p, "value": valueOf(o.target),
               "tagsA": tagNames(o.tags[wA]), "tagsB": tagNames(o.tags[wB])}
    if o.target >= 0: r["state"] = stateJson(o.target)
    else: r["terminal"] = %(($toTerminal(o.target))[1 .. ^1])
    result.add r

proc guard(body: proc(): JsonNode): cstring =
  try: cstring($body())
  except CatchableError as e: cstring($(%*{"error": e.msg}))

proc fbLoad(text: cstring): cstring {.exportc.} =
  guard(proc(): JsonNode = load($text))

proc fbAnalyse(code: int): cstring {.exportc.} =
  guard(proc(): JsonNode =
    if not E.loaded: raise newException(ValueError, "no values file loaded")
    analyse(code))

proc fbOutcomes(code: int, a, b: cstring): cstring {.exportc.} =
  guard(proc(): JsonNode =
    if not E.loaded: raise newException(ValueError, "no values file loaded")
    outcomes(code, $a, $b))

proc fbEncode(pos: cstring, dmgA, condA, coilA, legsA, dmgB, condB, coilB, legsB: int): int {.exportc.} =
  ## State code from its fields (cond: 0 ok, 1 off, 2 stunned; coil: 0 rear, 1 lead).
  var s = State(pos: parsePos($pos))
  s.f[wA] = Fighter(dmg: dmgA, cond: Cond(condA), coil: Coil(coilA), legs: legsA != 0)
  s.f[wB] = Fighter(dmg: dmgB, cond: Cond(condB), coil: Coil(coilB), legs: legsB != 0)
  encode(canonical(s), E.d)
