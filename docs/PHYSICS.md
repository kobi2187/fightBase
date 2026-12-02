# Mechanics of joint locks, throws and trips

`src/solver/physics.nim` models these techniques as **flawless technique against a
hard, fully resisting opponent**. Every lock, throw and trip is split in two:

1. **The entry.** For a lock, this is isolating his limb. For a throw or trip, it is
   getting under his centre of mass from a direction he isn't braced against. Against
   resistance this is the real contest. It remains a per-position parameter, and it is
   the part that robustness checks should question first:
   - `lockArm` and `lockClinch*` for locks;
   - `throwDom`, `throwEven`, `throwSub` and `throwBehind` for throws;
   - `tripClose`, `tripArm` and `tripClinch*` for trips.
2. **The mechanics once the entry is there.** These are computed from forces and
   torques, as described below.

The opponent's height and strength settings act through these mechanics: his mass,
centre-of-mass height, limb length and muscle strength. They are not a separate
fudge factor.

## Joint locks (elbow)

| Quantity | Value | Basis |
|---|---|---|
| Your applied torque | `lockForce` 600 N × `forearmLever` 0.27 m × his height ≈ 162 Nm | A two-hand pull plus body weight, applied at his wrist; his forearm is the lever. |
| His resisting torque | `elbowFlexTorque` 66 Nm × his strength × condition | Isometric elbow flexion in men is about 66 Nm and in women about 35 Nm ([Med Sci Sports Exerc 2013, n = 419](https://pmc.ncbi.nlm.nih.gov/articles/PMC3544152/table/T2)). The data are noisy; a systematic review warns that measurement set-ups vary widely ([review](https://read.qxmd.com/read/29796109/normative-values-of-isometric-elbow-strength-in-healthy-adults-a-systematic-review)). |
| P(lock goes on \| limb isolated) | logistic(`lockSharpness` × ln(applied / resisting)) | A contest of torques. At 162 Nm against 66 Nm it is 0.94; against a strong man (79 Nm) it is 0.90. |
| Injury threshold | log-normal: median `elbowInjuryTorque` 75 Nm, σ = 0.35, scaled by his joint size | In dynamic hyperextension of female cadaver elbows, 50% risk of any injury at 56 Nm and of dislocation at 93 Nm ([Stapp 2004](https://vtechworks.lib.vt.edu/items/24f43e71-aed3-41e0-a97e-157a7a4f4e7e)). I scaled the median up for adult male joints. Human cadaver arms dislocated at about 600 N in pure hyperextension ([2025](https://pmc.ncbi.nlm.nih.gov/articles/PMC13045525/)). |
| P(lock ends it) | P(injury) × (1 − `lockRelief` 0.4) | Standing, he can often relieve a lock by dropping or rolling with it. He then ends up down and hurt (one damage level, stunned) instead of finished. |

Wrist locks are modelled through the same elbow chain. For scale, forearm rotation
strength resisting a twist is only 13–16 Nm
([PubMed 12121684](https://pubmed.ncbi.nlm.nih.gov/12121684/)), so a wrist lock that is
isolated overpowers even more easily. The physics says that once the limb is isolated,
a flawless lock works. Whether you can isolate it is the open question, and the entry
parameters carry it.

### OpenSim calibration (model version 4)

`tools/biomech/opensim_calibrate.py` runs OpenSim 4.6 on the standard `arm26` model and on
the Stanford wrist model from opensim-models. It fully activates the muscles and solves
muscle–tendon equilibrium at each joint angle. Its output is committed in
`data/biomech.json`.

| | OpenSim | Measured norm | Used for |
|---|---|---|---|
| Peak elbow flexion | 64.6 Nm at 90° | 66 Nm in men | Validation: within 2% |
| Elbow flexion at 10° (an armbar) | 30 Nm, 47% of peak | none | `lockAngleFraction` = 0.468 |
| Peak elbow extension | about 40 Nm | 56 Nm | Not used (arm26's triceps are weaker than the norm) |
| Wrist extension, wrist bent 60° | 5.4 Nm (peak 8 Nm) | none | Wrist locks overpower even more easily |

The solver takes the curve's shape from OpenSim and its magnitude from the norms. One
generic model isn't an average person, so I checked its absolute numbers against the
norms instead of using them directly.

**What it changed.** His resisting torque at the lock angle dropped from 66 to 31 Nm.
Once the limb is isolated, a flawless lock goes on 99% of the time, up from 90–94%,
even against a strong opponent.

**What it didn't change.** P(safe) moved by at most 0.5 points: aikido from the clinch
against a striker, 51.7% to 52.2%. The other arts didn't move. The lock mechanics were
never the bottleneck: the outcome is decided by the isolation entry, which is still an
assumption. Data on how often entries succeed against resistance, such as grappling
competition statistics, would move the results; more mechanics would not.

## Throws and trips

| Quantity | Value | Basis |
|---|---|---|
| Static tipping force | m g × `baseHalfWidth` / `comHeight`. For an 80 kg man: 0.16 m base, 0.98 m centre of mass, 128 N | Tipping a rigid body over the edge of its base of support. |
| His bracing | × `braceFactor` 4 × his strength. Off balance, he keeps `resistOff` = 50% of it; stunned, `resistStunned` = 25% | Bracing (leaning into the push, lowering his weight) multiplies the force needed. Off balance he can barely brace, which is kuzushi. |
| His mass | `massRef` 80 kg × height^2.5 × √strength | Mass grows faster than height; a stronger build carries more muscle. |
| Your force | `throwForceRef` 700 N × your strength | What legs, hips and grips put into him. |
| P(he goes over \| entry) | logistic(`throwSharpness` × ln(your force / tipping force)) | A contest of forces. |

The resulting P(he goes over | entry):

| Opponent | Mass | Tipping force (alert) | Alert | Off balance | Stunned |
|---|---|---|---|---|---|
| Average | 80 kg | 513 N | 0.72 | 0.91 | 0.97 |
| 10% shorter | 62 kg | 394 N | 0.85 | 0.96 | 0.99 |
| 10% taller | 102 kg | 650 N | 0.55 | 0.84 | 0.94 |
| Strong | 88 kg | 674 N | 0.53 | 0.84 | 0.94 |
| Taller and strong | 111 kg | 855 N | 0.35 | 0.71 | 0.89 |

I set the entry chances so that an average opponent gives the same overall success as
in model version 2. What changed is how build and condition act on the outcome; the
baseline is unchanged.

## Limits

- **Cadaver data:** the cadaver thresholds come from dynamic loading of mostly female
  specimens. Male thresholds are an extrapolation.
- **Strength data:** elbow strength norms vary with joint angle and measurement set-up.
- **Bracing factor:** `braceFactor` and the logistic sharpness values are modelling
  choices, not measurements. They belong to the "mechanics of locks & throws" family,
  so the robustness analysis perturbs them.
- **Execution:** flawless technique is an upper bound. Real execution under adrenaline
  is worse, and that shortfall sits inside the entry parameters.
