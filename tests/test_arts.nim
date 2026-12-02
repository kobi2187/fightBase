## Martial arts, the opponent's build and the engine database plan.

import std/[unittest, sets]
import solver/[core, params, rules, game, solve, engine_db]

const small = Dims(damageLevels: 2)

proc value(p: Params, a, b: string, pos: Pos): float =
  let g = buildGame(p, findStyle(a).arsenal, findStyle(b).arsenal, small, mSelfDefense, [State(pos: pos)])
  solveGame(g, 1e-9).value[g.stateId(State(pos: pos))]

suite "martial arts":
  test "a defender trained in several arts has the union of their techniques":
    let u = findStyle("trained+judo+aikido")
    check u.techniques == findStyle("trained").techniques + findStyle("judo").techniques +
                          findStyle("aikido").techniques
    check aJointLock in u.techniques and aThrow in u.techniques and aRedirect in u.techniques

  test "every art is a defender style and fits the solver's move limit":
    for art in arts:
      check findStyle(art).role == "defender"
      let g = buildGame(defaultParams(), findStyle("trained+" & art).arsenal, findStyle("striker").arsenal,
                        small, mSelfDefense, [State(pos: pMid), State(pos: pClinch), State(pos: pArmA)])
      check g.states.len > 0

  test "arm control: the controller can lock, trip and strike; the other can strip or tie up":
    let p = defaultParams()
    let s = State(pos: pArmA)
    let x = legalActions(p, s, wA, findStyle("trained+aikido").arsenal, small)
    let y = legalActions(p, s, wB, findStyle("brawler").arsenal, small)
    check aJointLock in x and aTrip in x and aHold in x
    check aBreak in y and aGrab in y and aJointLock notin y

  test "a redirect needs a committed attack; against a haymaker it can take the arm":
    let p = defaultParams()
    let s = State(pos: pMid)
    var armed = 0.0
    for o in resolve(p, s, aRedirect, aHaymaker, small, detailed = true):
      if etArm in o.tags[wA]: armed += o.p
    check armed > 0.0
    var none = 0.0
    for o in resolve(p, s, aRedirect, aCover, small, detailed = true):
      if etArm in o.tags[wA]: none += o.p
    check none == 0.0

suite "the opponent's build":
  test "a stronger opponent is more dangerous, a weaker one less":
    var strong = defaultParams()
    strong.strengthB = 1.2
    var weak = defaultParams()
    weak.strengthB = 0.8
    let base = value(defaultParams(), "trained", "brawler", pMid)
    check value(strong, "trained", "brawler", pMid) < base
    check value(weak, "trained", "brawler", pMid) > base

  test "a taller opponent out-reaches you at kicking range":
    var tall = defaultParams()
    tall.heightB = 1.1
    check value(tall, "trained", "striker", pLong) < value(defaultParams(), "trained", "striker", pLong)

suite "engine database":
  test "default and full plans":
    check planSetups(false).len == 30
    check planSetups(true).len == 33 * 3 * 9 * 2
    var keys: HashSet[string]
    for s in planSetups(true): keys.incl s.key
    check keys.len == planSetups(true).len
    check defenderName("trained", ["judo", "aikido"]) == "trained+aikido+judo"
