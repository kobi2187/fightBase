## The engine database: every solved setup the 3D viewer's Engine tab can open,
## in one SQLite file.
##
## A setup is a defender (a base profile plus any martial arts), an attacker,
## the attacker's build (height and strength relative to you) and whether you
## can run away. For each setup the database stores the solved value of every
## reachable position; the viewer recomputes moves, outcome distributions and
## both mixed strategies from those values with the solver's own rules
## compiled to JavaScript (src/engine_js.nim), so nothing else is needed.
##
## Schema
##   meta(key, value)                      model version, creation time
##   setups(id, key, defender, arts, attacker, height, strength, cornered,
##          positions, exploitability, doc)
##     doc: the values document without its values (parameters exactly as
##     solved, both arsenals, starting situations), as JSON
##   vals(setup, code, value)              value = P(safe) in millionths
##
## Building is resumable: setups already in the file are skipped, the rest are
## solved in parallel worker processes and inserted as each one finishes.

import std/[algorithm, json, math, os, osproc, sequtils, strformat, strutils, times]
import db_connector/db_sqlite
import core

type
  DbSetup* = object
    defender*: string     ## "untrained", "trained" or "trained+judo+aikido" (arts sorted)
    attacker*: string
    height*, strength*: float
    cornered*: bool

const arts* = ["aikido", "hapkido", "judo", "kravmaga", "wingchun"]

proc key*(s: DbSetup): string =
  &"{s.defender}|{s.attacker}|h{s.height:.2f}|s{s.strength:.2f}|" & (if s.cornered: "cornered" else: "flee")

proc artsOf*(defender: string): seq[string] =
  let parts = defender.split('+')
  if parts.len > 1: parts[1 .. ^1] else: @[]

proc defenderName*(base: string, chosen: openArray[string]): string =
  ## Canonical name: the base profile, then the arts in alphabetical order.
  var xs = chosen.toSeq
  xs.sort()
  if xs.len == 0: base else: base & "+" & xs.join("+")

proc planSetups*(full: bool): seq[DbSetup] =
  ## Default: the common setups (a few MB, committed with the viewer).
  ## Full: every combination of arts, attacker, height and strength.
  let attackers = stylesWithRole("attacker")
  var defenders: seq[(string, seq[bool])]     # name, which cornered variants
  if full:
    defenders.add ("untrained", @[true, false])
    for mask in 0 ..< (1 shl arts.len):
      var chosen: seq[string]
      for i, a in arts:
        if (mask and (1 shl i)) != 0: chosen.add a
      defenders.add (defenderName("trained", chosen), @[true, false])
  else:
    defenders.add ("untrained", @[true, false])
    defenders.add ("trained", @[true, false])
    for a in arts: defenders.add (defenderName("trained", [a]), @[true])
    defenders.add (defenderName("trained", arts), @[true])
  let heights = if full: @[0.9, 1.0, 1.1] else: @[1.0]
  let strengths = if full: @[0.8, 1.0, 1.2] else: @[1.0]
  for (d, variants) in defenders:
    for a in attackers:
      for h in heights:
        for s in strengths:
          for c in variants:
            result.add DbSetup(defender: d, attacker: a, height: h, strength: s, cornered: c)

proc openEngineDb*(path: string): DbConn =
  createDir(path.parentDir)
  result = open(path, "", "", "")
  result.exec(sql"PRAGMA journal_mode = WAL")
  result.exec(sql"PRAGMA synchronous = NORMAL")
  result.exec(sql"CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT)")
  result.exec(sql"""CREATE TABLE IF NOT EXISTS setups(
    id INTEGER PRIMARY KEY, key TEXT UNIQUE NOT NULL, defender TEXT NOT NULL, arts TEXT NOT NULL,
    attacker TEXT NOT NULL, height REAL NOT NULL, strength REAL NOT NULL, cornered INTEGER NOT NULL,
    positions INTEGER NOT NULL, exploitability REAL NOT NULL, doc TEXT NOT NULL)""")
  result.exec(sql"""CREATE TABLE IF NOT EXISTS vals(
    setup INTEGER NOT NULL, code INTEGER NOT NULL, value INTEGER NOT NULL,
    PRIMARY KEY (setup, code)) WITHOUT ROWID""")
  let model = result.getValue(sql"SELECT value FROM meta WHERE key = 'model'")
  if model.len > 0 and model != modelVersion:
    # Values from older rules would be read with the new ones: start over.
    result.exec(sql"DELETE FROM vals")
    result.exec(sql"DELETE FROM setups")
  result.exec(sql"INSERT OR REPLACE INTO meta(key, value) VALUES ('model', ?)", modelVersion)

proc hasSetup*(db: DbConn, s: DbSetup): bool =
  db.getValue(sql"SELECT id FROM setups WHERE key = ?", s.key).len > 0

proc insertSetup*(db: DbConn, s: DbSetup, doc: JsonNode) =
  ## doc: a values document from `fightsolve engine` (fightbase-values-1).
  let values = doc["values"]
  var meta = doc.copy
  meta.delete("values")
  meta["key"] = %s.key
  db.exec(sql"BEGIN")
  let id = db.insertID(sql"""INSERT INTO setups(key, defender, arts, attacker, height, strength,
    cornered, positions, exploitability, doc) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
    s.key, s.defender, artsOf(s.defender).join("+"), s.attacker, s.height, s.strength,
    ord(s.cornered), values.len, doc{"exploitability"}.getFloat, $meta)
  for row in values:
    db.exec(sql"INSERT INTO vals(setup, code, value) VALUES (?, ?, ?)",
            id, row[0].getInt, int(round(row[1].getFloat * 1e6)))
  db.exec(sql"COMMIT")

proc buildEngineDb*(exe, path: string, full: bool, jobs: int, quiet = false) =
  ## Solve every planned setup that is not in the database yet (in parallel
  ## worker processes running `exe engine`) and insert it.
  let db = openEngineDb(path)
  defer: db.close()
  let tmp = path.parentDir / ".engine-db-work"
  createDir(tmp)
  var todo: seq[DbSetup]
  for s in planSetups(full):
    if not db.hasSetup(s): todo.add s
  let total = planSetups(full).len
  if not quiet:
    echo &"Engine database {path}: {total} setups, {total - todo.len} present, {todo.len} to solve on {jobs} cores"
  if todo.len == 0: return
  var cmds: seq[string]
  var outs: seq[string]
  for i, s in todo:
    let o = tmp / &"setup{i}.json"
    outs.add o
    cmds.add quoteShellCommand(@[exe, "engine", "--a", s.defender, "--b", s.attacker,
      "--height", $s.height, "--strength", $s.strength, "--out", o, "--quiet"] &
      (if s.cornered: @["--no-flee"] else: @[]))
  let t0 = epochTime()
  var done = 0
  proc after(i: int, p: Process) =
    let code = p.peekExitCode
    inc done
    if code == 0 and fileExists(outs[i]):
      db.insertSetup(todo[i], parseFile(outs[i]))
      removeFile(outs[i])
      if not quiet:
        let el = epochTime() - t0
        echo &"  [{done}/{todo.len}] {todo[i].key} ({el / 60:.1f} min, ~{el / done.float * float(todo.len - done) / 60:.0f} min left)"
    else:
      stderr.writeLine &"  [{done}/{todo.len}] {todo[i].key}: FAILED (exit {code})"
  discard execProcesses(cmds, options = {poStdErrToStdOut, poUsePath}, n = jobs, afterRunEvent = after)
  db.exec(sql"INSERT OR REPLACE INTO meta(key, value) VALUES ('built', ?)", $now())
  db.exec(sql"PRAGMA wal_checkpoint(TRUNCATE)")
  removeDir(tmp)
