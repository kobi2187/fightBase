## Mechanics of joint locks, throws and trips, assuming FLAWLESS technique
## against a HARD (fully resisting) opponent.
##
## The model splits each technique into
##   1. an entry: getting the limb isolated, or getting under his centre of
##      mass from a direction he is not braced against. This is the real
##      contest against a resisting opponent and stays a per-position
##      parameter (lockArm, tripClose, throwDom, ...), and
##   2. the mechanics once the entry is there, computed here from forces and
##      torques: does your applied torque overpower his resisting muscles, does
##      it exceed the joint's injury threshold, is your force enough to tip his
##      body over its base of support.
##
## Reference values (see docs/PHYSICS.md for the sources and their limits):
## - Elbow in hyperextension, dynamic loading (female cadaver elbows, Stapp
##   2004): 50% risk of any injury at 56 Nm, of dislocation at 93 Nm. Adult
##   male joints are larger; the default threshold is scaled up to 75 Nm.
## - Isometric elbow flexion strength, men: about 66 Nm (extension about
##   56 Nm); women about half (Med Sci Sports Exerc 2013, n = 419). Its
##   dependence on elbow angle comes from OpenSim (arm26): at the angle where
##   an armbar bites (10 degrees of flexion) it is 47% of the peak.
## - Forearm pronation/supination strength resisting a wrist twist: 13-16 Nm.
##
## Everything a fighter's build changes goes through his mass, centre-of-mass
## height, limb length and muscle strength, so the opponent's height and
## strength settings act through the mechanics instead of fixed exponents.

import std/math
import core, params

proc heightOf*(p: Params, w: Who): float {.inline.} = (if w == wA: 1.0 else: p.heightB)
proc strengthOf*(p: Params, w: Who): float {.inline.} = (if w == wA: 1.0 else: p.strengthB)

proc bodyMass*(p: Params, w: Who): float =
  ## kg. Mass grows faster than height (roughly height^2.5); a stronger build
  ## of the same height carries more muscle.
  p.massRef * pow(heightOf(p, w), 2.5) * sqrt(strengthOf(p, w))

proc logistic(x: float): float {.inline.} = 1.0 / (1.0 + exp(-x))

proc erfApprox(x: float): float =
  ## Abramowitz & Stegun 7.1.26 (|error| < 1.5e-7). Used instead of math.erf so
  ## the native solver and the JavaScript build compute identical numbers.
  let t = 1.0 / (1.0 + 0.3275911 * abs(x))
  let y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t +
                 0.254829592) * t * exp(-x * x)
  if x >= 0.0: y else: -y

proc normalCdf(x: float): float {.inline.} = 0.5 * (1.0 + erfApprox(x / sqrt(2.0)))

proc conditionResist(p: Params, c: Cond): float =
  ## How much of his strength he can still put into resisting.
  case c
  of cOk: 1.0
  of cOff: p.resistOff
  of cStunned: p.resistStunned

# ---------------------------------------------------------------------------
# Joint locks
# ---------------------------------------------------------------------------

proc lockAppliedTorque*(p: Params, w: Who, o: Who): float =
  ## Nm at his elbow: your two-hand pull plus body weight, through his forearm
  ## as the lever (its length scales with his height).
  p.lockForce * strengthOf(p, w) * p.forearmLever * heightOf(p, o)

proc lockResistTorque*(p: Params, o: Who, c: Cond): float =
  ## Nm: his elbow flexors fighting the straightening, at the lock angle. Near
  ## full extension their moment arms are short: OpenSim's arm26 (which
  ## reproduces the measured 66 Nm peak within 2%) gives 47% of peak at
  ## 10 degrees of flexion (tools/biomech/opensim_calibrate.py, data/biomech.json).
  p.elbowFlexTorque * p.lockAngleFraction * strengthOf(p, o) * conditionResist(p, c)

proc lockOverpower*(p: Params, w, o: Who, c: Cond): float =
  ## P(the lock goes on | the limb is isolated): a contest of torques.
  logistic(p.lockSharpness * ln(lockAppliedTorque(p, w, o) / lockResistTorque(p, o, c)))

proc lockInjury*(p: Params, w, o: Who): float =
  ## P(the applied torque exceeds the joint's injury threshold), log-normal
  ## threshold around the median (larger joints of a bigger, stronger man hold more).
  let median = p.elbowInjuryTorque * pow(heightOf(p, o), 2.0) * sqrt(strengthOf(p, o))
  normalCdf(ln(lockAppliedTorque(p, w, o) / median) / p.elbowInjurySigma)

proc lockFinishChance*(p: Params, w, o: Who): float =
  ## P(a lock that went on ends it): the joint is injured and he could not
  ## relieve it by dropping or rolling with it (standing, he often can).
  lockInjury(p, w, o) * (1.0 - p.lockRelief)

# ---------------------------------------------------------------------------
# Throws and trips
# ---------------------------------------------------------------------------

proc tipForce*(p: Params, o: Who, c: Cond): float =
  ## N to push his centre of mass past the edge of his base of support:
  ## m g (base half-width / centre-of-mass height), multiplied by how hard he
  ## braces against it (an off-balance or stunned man barely can).
  let h = heightOf(p, o)
  let still = bodyMass(p, o) * 9.81 * (p.baseHalfWidth * h) / (p.comHeight * h)
  let brace = 1.0 + (p.braceFactor * strengthOf(p, o) - 1.0) * conditionResist(p, c)
  still * max(brace, 1.0)

proc throwForce*(p: Params, w: Who): float =
  ## N a thrower can put into the opponent through legs, hips and grips.
  p.throwForceRef * strengthOf(p, w)

proc throwFeasible*(p: Params, w, o: Who, c: Cond): float =
  ## P(your force tips him | you got the entry): a contest of forces.
  logistic(p.throwSharpness * ln(throwForce(p, w) / tipForce(p, o, c)))
