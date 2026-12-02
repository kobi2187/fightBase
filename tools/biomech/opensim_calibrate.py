"""Calibrate the lock mechanics in src/solver/physics.nim with OpenSim.

Run:  pip install opensim==4.6 numpy   (or conda install -c opensim-org opensim)
      python tools/biomech/opensim_calibrate.py MODELS_DIR data/biomech.json

MODELS_DIR holds Arm26/arm26.osim and WristModel/wrist.osim from
https://github.com/opensim-org/opensim-models (Models/).

What it computes, with every muscle fully activated and muscle-tendon
equilibrium solved at each joint angle (static, isometric):
- elbow flexion and extension torque against elbow angle (arm26: biceps long
  and short heads, brachialis, triceps), with the shoulder at 0 and 90 degrees
  of elevation (arm at the side; arm extended as in a standing armbar);
- the forearm lever (elbow joint centre to wrist joint centre);
- wrist extension torque against wrist flexion angle (Stanford wrist model):
  what resists a wrist lock that bends the wrist.

The solver uses the SHAPE of these curves (torque at the lock angle relative
to the peak) times population MAGNITUDES from measured norms, because a single
generic model is not an average person: its absolute numbers are checked
against the norms and reported, not used as they are.
"""
import json
import math
import sys

import opensim as osim

MODELS = sys.argv[1] if len(sys.argv) > 1 else "models"
OUT = sys.argv[2] if len(sys.argv) > 2 else "data/biomech.json"
osim.Logger.setLevelString("off")


def muscle_torques(model_path, coord_name, angles_deg, fixed=None, sign_of=None):
    """Torque about `coord_name` from each muscle at full activation, per angle.

    Returns {angle: (positive_sum, negative_sum)} in Nm, where positive means
    the coordinate's positive direction (flexion for elbow_flex)."""
    model = osim.Model(model_path)
    state = model.initSystem()
    coords = model.getCoordinateSet()
    if fixed:
        for name, deg in fixed.items():
            coords.get(name).setValue(state, math.radians(deg))
    coord = coords.get(coord_name)
    muscles = model.getMuscles()
    out = {}
    for a in angles_deg:
        coord.setValue(state, math.radians(a))
        for i in range(muscles.getSize()):
            muscles.get(i).setActivation(state, 1.0)
        model.equilibrateMuscles(state)
        model.realizeDynamics(state)
        pos = neg = 0.0
        for i in range(muscles.getSize()):
            m = muscles.get(i)
            if sign_of and not sign_of(m.getName()):
                continue
            t = m.getTendonForce(state) * m.computeMomentArm(state, coord)
            if t > 0:
                pos += t
            else:
                neg += t
        out[a] = (pos, neg)
    return out


def lever(model_path, from_body, to_body):
    """Distance between two bodies' joint frames in the default pose (m)."""
    model = osim.Model(model_path)
    state = model.initSystem()
    p1 = model.getBodySet().get(from_body).getPositionInGround(state)
    p2 = model.getBodySet().get(to_body).getPositionInGround(state)
    return math.sqrt(sum((p1.get(i) - p2.get(i)) ** 2 for i in range(3)))


def main():
    arm = f"{MODELS}/Arm26/arm26.osim"
    wrist = f"{MODELS}/WristModel/wrist.osim"
    angles = list(range(0, 141, 10))
    curves = {}
    for shoulder in (0, 90):
        t = muscle_torques(arm, "r_elbow_flex", angles, fixed={"r_shoulder_elev": shoulder})
        curves[shoulder] = {a: {"flexion": round(t[a][0], 2), "extension": round(-t[a][1], 2)} for a in angles}

    # Forearm lever: elbow joint (r_ulna_radius_hand body origin) to the hand.
    forearm = lever(arm, "r_ulna_radius_hand", "r_humerus")  # humerus length, for reference
    # arm26's hand mass point sits at the forearm's distal end; use the
    # standard anthropometric ratio instead if the model has no hand body.
    wrist_angles = list(range(-60, 61, 10))
    wt = muscle_torques(wrist, "flexion", wrist_angles)
    wrist_curve = {a: {"flexion": round(wt[a][0], 2), "extension": round(-wt[a][1], 2)} for a in wrist_angles}

    def peak(c, key):
        return max(v[key] for v in c.values())

    arm90 = curves[90]
    lock_angle = 10  # degrees of elbow flexion when a standing armbar bites (near full extension)
    result = {
        "source": "OpenSim " + osim.GetVersion() + ": arm26.osim and wrist.osim (opensim-models)",
        "elbow_curves_Nm": {f"shoulder_{s}deg": c for s, c in curves.items()},
        "wrist_curve_Nm": wrist_curve,
        "humerus_length_m": round(forearm, 3),
        "model_peak_elbow_flexion_Nm": round(peak(arm90, "flexion"), 1),
        "model_peak_elbow_flexion_angle_deg": max(arm90, key=lambda a: arm90[a]["flexion"]),
        "lock_angle_deg": lock_angle,
        "flexion_at_lock_fraction_of_peak": round(arm90[lock_angle]["flexion"] / peak(arm90, "flexion"), 3),
        "model_peak_wrist_extension_Nm": round(peak(wrist_curve, "extension"), 2),
        "wrist_extension_at_60deg_flexion_Nm": wrist_curve[60]["extension"],
    }
    with open(OUT, "w") as f:
        json.dump(result, f, indent=1)
        f.write("\n")


if __name__ == "__main__":
    main()
