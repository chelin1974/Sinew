"""Writes Packages/SinewKit/Sources/SinewKit/Resources/motions.json: an animation for every exercise
in the library, and optionally an HTML preview of them all.

    python3 tools/motions/motions.py                    # check and write motions.json
    python3 tools/motions/motions.py --preview out.html # also write a preview page

Each motion is a loop of keyframes. A keyframe is reached over `duration` seconds, held for `hold`
seconds, and may carry a short label shown under the animation ("Lower", "Drive up"). One body point
(the anchor) is pinned in place, usually the toes; points listed in `fixed` must stay put, and no
point may go through the floor. See figure.py for the angle conventions.
"""

import json
import math
import pathlib
import sys

from figure import DEFAULT_POSE, LENGTHS, angle_of, check, cycle, placed, pose_at, wrapped

ROOT = pathlib.Path(__file__).resolve().parents[2]
RESOURCES = ROOT / "Packages/SinewKit/Sources/SinewKit/Resources"
SAMPLES = ROOT / "Packages/SinewKit/Tests/SinewKitTests/Fixtures/motion-samples.json"


def pose(base=None, arms=None, legs=None, near_arm=None, far_arm=None, near_leg=None, far_leg=None, **angles):
    """A full pose: `base` (or standing), then both arms or legs, then one side, then single angles.
    arms and *_arm are (upper arm, forearm); legs and *_leg are (thigh, shin) or (thigh, shin, foot)."""
    p = dict(base or DEFAULT_POSE)
    for side, value in (("near", arms), ("far", arms), ("near", near_arm), ("far", far_arm)):
        if value:
            p[side + "UpperArm"], p[side + "Forearm"] = value
    for side, value in (("near", legs), ("far", legs), ("near", near_leg), ("far", far_leg)):
        if value:
            p[side + "Thigh"], p[side + "Shin"] = value[0], value[1]
            if len(value) > 2:
                p[side + "Foot"] = value[2]
    p.update(angles)
    return p


def halfway(a, b):
    return {k: (a[k] + b[k]) / 2 for k in a}


def steps(make, start, end, count, duration, label):
    """Keyframes for a transition the figure has to solve along the way (hands on a bar, feet on the
    floor): `make(x)` for `count` evenly spaced values after `start` up to `end`."""
    return [key(make(start + (end - start) * (i + 1) / count), duration / count, 0.0, label) for i in range(count)]


def key(p, duration=1.2, hold=0.3, label=None):
    k = {"pose": p, "duration": duration, "hold": hold}
    if label:
        k["label"] = label
    return k


MOTIONS = {}


def motion(exercise_id, keyframes, anchor=("nearHeel", 0.0, 0.0), view="side", props=(), fixed=("nearHeel", "nearToe"), floor=True):
    m = {"view": view, "anchor": {"point": anchor[0], "at": [anchor[1], anchor[2]]},
         "keyframes": keyframes, "fixed": list(fixed), "props": []}
    if not floor:
        m["floor"] = False
    m["props"] = [p(m) if callable(p) else p for p in props]
    MOTIONS[exercise_id] = m
    return m


def at(m, keyframe, point):
    """Where `point` is in a keyframe, for placing props."""
    return placed(m["keyframes"][keyframe]["pose"], m)[point]


def frame_of(anchor=("nearHeel", 0.0, 0.0), view="side"):
    return {"view": view, "anchor": {"point": anchor[0], "at": [anchor[1], anchor[2]]}}


def reach(p, target, side="near", limb="arm", anchor=("nearHeel", 0.0, 0.0), view="side", both=True):
    """`p` with one arm (hand) or leg (ankle) bent to put its end on `target`, in world metres.
    With `both`, the other side copies it, as in most bilateral exercises."""
    m = frame_of(anchor, view)
    pts = placed(p, m)
    if limb == "arm":
        root, first, second = pts[side + "Shoulder"], "UpperArm", "Forearm"
        a = LENGTHS["upperArm"] * p[side + "UpperArmScale"]
        b = (LENGTHS["forearm"] + LENGTHS["hand"]) * p[side + "ForearmScale"]  # assumes a straight wrist
    else:
        root, first, second = pts[side + "Hip"], "Thigh", "Shin"
        a = LENGTHS["thigh"] * p[side + "ThighScale"]
        b = LENGTHS["shin"] * p[side + "ShinScale"]
    v = (target[0] - root[0], target[1] - root[1])
    d = min(max(math.hypot(*v), abs(a - b) + 1e-6), a + b - 1e-6)
    base = angle_of(v)
    alpha = math.degrees(math.acos((a * a + d * d - b * b) / (2 * a * d)))
    best = None
    for sign in (1, -1):
        u = base + sign * alpha
        joint = (root[0] + a * math.sin(math.radians(u)), root[1] - a * math.cos(math.radians(u)))
        w = angle_of((target[0] - joint[0], target[1] - joint[1]))
        bend = wrapped(w - u) if limb == "arm" else wrapped(u - w)
        if 0 <= bend <= 175 and (best is None or bend < best[2]):
            best = (u, w, bend)
    if best is None:
        raise ValueError(f"can't reach {target} with the {side} {limb}")
    out = dict(p)
    sides = ("near", "far") if both else (side,)
    # Keep each angle within half a turn of where it was, so the animation turns the short way.
    for s in sides:
        out[s + first] = round(p[s + first] + wrapped(best[0] - p[s + first]), 1)
        out[s + second] = round(out[s + first] + wrapped(best[1] - out[s + first]), 1)
    return out


def solve(p, angle, point, axis, target, lo, hi, anchor=("nearHeel", 0.0, 0.0), view="side"):
    """`p` with `angle` set, by bisection between lo and hi, so `point`'s x (axis 0) or y (axis 1) is `target`."""
    m = frame_of(anchor, view)

    def value(x):
        return placed(dict(p, **{angle: x}), m)[point][axis] - target

    a, b = lo, hi
    fa = value(a)
    for _ in range(60):
        mid = (a + b) / 2
        fm = value(mid)
        if (fm > 0) == (fa > 0):
            a, fa = mid, fm
        else:
            b = mid
    return dict(p, **{angle: round((a + b) / 2, 1)})


# Props. Fixed ones are in world metres; held ones follow a body point.
def held(kind, point="nearHand", dx=0.0, dy=0.0, both=False):
    p = {"kind": kind, "at": point}
    if dx or dy:
        p["offset"] = [round(dx, 3), round(dy, 3)]
    if both:
        p["both"] = True
    return p


def pad(x1, y1, x2, y2):
    return {"kind": "pad", "points": [round(v, 3) for v in (x1, y1, x2, y2)]}


def frame(x1, y1, x2, y2):
    return {"kind": "line", "points": [round(v, 3) for v in (x1, y1, x2, y2)]}


def box(x, y, w, h):
    return {"kind": "box", "rect": [round(v, 3) for v in (x, y, w, h)]}


def bar(x, y):
    return {"kind": "bar", "point": [round(x, 3), round(y, 3)]}


def cable(x, y, to="nearHand"):
    return {"kind": "cable", "from": [round(x, 3), round(y, 3)], "to": to}


def lever(x, y, to="nearHand"):
    return {"kind": "lever", "from": [round(x, 3), round(y, 3)], "to": to}


def band(a, b):
    return {"kind": "band", "fromPoint": a, "to": b}


def moving_pad(point, angle, length=0.3, dx=0.0, dy=0.0):
    p = {"kind": "pad", "at": point, "angle": angle, "length": length}
    if dx or dy:
        p["offset"] = [round(dx, 3), round(dy, 3)]
    return p


def bench_under(point, keyframe=0, x_from=-0.6, x_to=0.5, drop=0.06):
    """A flat bench whose top is just under `point` in a keyframe."""
    def make(m):
        x, y = at(m, keyframe, point)
        return pad(x + x_from, y - drop, x + x_to, y - drop)
    return make


def legs_of(make):
    """Two bench legs under a pad made by `make`."""
    def build(m):
        p = make(m)
        x1, y1, x2, y2 = p["points"]
        return [p, frame(x1 + 0.1, y1, x1 + 0.1, 0), frame(x2 - 0.1, y2, x2 - 0.1, 0)]
    return build


# Poses used by several exercises.
STAND = pose()
STAND_ARMS_FORWARD = pose(arms=(90, 90))
SQUAT_BOTTOM = pose(torso=140, legs=(95, -38), arms=(90, 90))
HINGE_BOTTOM = pose(torso=95, legs=(12, -8))  # hips back, soft knees, back flat
BENCH_HEIGHT = 0.45
SEAT = ("pelvis", 0.0, 0.5)  # seated on a bench or machine seat


def seated(**kw):
    """Sitting upright with feet flat on the floor in front."""
    p = pose(torso=kw.pop("torso", 178), **kw)
    return reach(p, (0.42, 0.0), limb="leg", anchor=SEAT)


def bench_seat(x1=-0.06, x2=0.35, back=True):
    props = [pad(x1, BENCH_HEIGHT, x2, BENCH_HEIGHT), frame(0.12, BENCH_HEIGHT, 0.12, 0)]
    if back:
        props.append(pad(-0.1, BENCH_HEIGHT + 0.02, -0.13, BENCH_HEIGHT + 0.7))
    return props


# Squats

def squat(exercise_id, bottom, props=(), top=None, down="Sit down and back", up="Drive up", **kw):
    top = top or pose(bottom, legs=(0, 0), torso=180)
    motion(exercise_id, [key(top, 1.2, 0.5, up), key(bottom, 2.0, 0.3, down)], props=props, **kw)


squat("bodyweight-squat", SQUAT_BOTTOM, top=STAND_ARMS_FORWARD)
squat("box-squat", pose(SQUAT_BOTTOM, torso=135, legs=(88, -25)), top=STAND_ARMS_FORWARD,
      props=[lambda m: box(at(m, 1, "pelvis")[0] - 0.3, 0, 0.36, at(m, 1, "pelvis")[1] - 0.06)],
      down="Sit back to the box")
GOBLET = (22, 165)
squat("goblet-squat", pose(SQUAT_BOTTOM, torso=150, legs=(98, -42), arms=GOBLET), top=pose(arms=GOBLET),
      props=[held("dumbbell", "nearHand", dy=0.03)])
BACK_BAR = (-50, 110)
squat("barbell-back-squat", pose(torso=138, legs=(94, -36), arms=BACK_BAR), top=pose(arms=BACK_BAR),
      props=[held("barbell", "nearShoulder", dx=-0.06, dy=0.03)])
# Elbows high, hands back at the shoulders: the forearms point across, so they are drawn short.
FRONT_BAR = dict(arms=(75, 235), nearForearmScale=0.45, farForearmScale=0.45)
squat("barbell-front-squat", pose(torso=158, legs=(98, -48), **FRONT_BAR), top=pose(**FRONT_BAR),
      props=[held("barbell", "nearShoulder", dx=0.07, dy=0.0)])
squat("smith-machine-squat", pose(torso=145, legs=(92, -30), arms=BACK_BAR), top=pose(arms=BACK_BAR),
      props=[held("barbell", "nearShoulder", dx=-0.06, dy=0.03),
             lambda m: frame(at(m, 0, "nearShoulder")[0] - 0.06, 0, at(m, 0, "nearShoulder")[0] - 0.06, 2.0)])

# Leg press: reclined, hips pinned, feet push a sled up and away at 45°.
LEG_PRESS_TORSO = 238
motion("leg-press", [
    key(pose(torso=LEG_PRESS_TORSO, legs=(128, 120, 218), arms=(60, 60)), 1.3, 0.4, "Press the platform away"),
    key(pose(torso=LEG_PRESS_TORSO, legs=(168, 78, 218), arms=(60, 60)), 2.0, 0.3, "Lower under control"),
], anchor=("pelvis", 0.0, 0.5), fixed=("pelvis",), props=[
    lambda m: pad(*at(m, 0, "pelvis"), *[a + 0.55 * b for a, b in zip(at(m, 0, "pelvis"), (-0.85, 0.53))]),
    moving_pad("nearAnkle", 218, 0.5, dx=0.03, dy=0.03),
    lambda m: frame(at(m, 0, "pelvis")[0] - 0.2, 0, at(m, 0, "pelvis")[0] - 0.2, 0.45),
])
motion("hack-squat", [
    key(pose(torso=168, legs=(-8, -10, 98), arms=(10, 155)), 1.2, 0.5, "Drive up"),
    key(pose(torso=168, legs=(85, -45, 98), arms=(10, 155)), 2.0, 0.3, "Lower until your thighs are flat"),
], props=[lambda m: pad(at(m, 1, "pelvis")[0] - 0.12, 0.2, at(m, 0, "nearShoulder")[0] - 0.4, 2.0)])

# Hinges

def hinge(exercise_id, bottom, top=None, props=(), down="Push your hips back", up="Squeeze up", **kw):
    motion(exercise_id, [key(top or STAND, 1.2, 0.5, up), key(bottom, 1.8, 0.3, down)], props=props, **kw)


hinge("dumbbell-romanian-deadlift", HINGE_BOTTOM, props=[held("dumbbell", "nearHand", dy=-0.02)])
hinge("barbell-romanian-deadlift", HINGE_BOTTOM, props=[held("barbell", "nearHand", dy=-0.02)])
DEADLIFT_BOTTOM = reach(pose(torso=118, legs=(70, -25)), (0.27, 0.225))
hinge("barbell-deadlift", DEADLIFT_BOTTOM, props=[held("barbell", "nearHand")],
      down="Lower the bar to the floor", up="Push the floor away")
hinge("trap-bar-deadlift", pose(torso=130, legs=(80, -32)), props=[held("dumbbell", "nearHand", dy=-0.02)],
      down="Sit down to the handles", up="Stand tall")
motion("kettlebell-swing", [
    key(pose(arms=(90, 90)), 0.6, 0.1, "Snap the hips through"),
    key(pose(torso=105, legs=(25, -15), arms=(-20, -15)), 0.7, 0.0, "Hike it back between your legs"),
], props=[held("kettlebell", "nearHand")])

# Bridges: shoulders down, feet planted, hips lift.
FEET = (0.72, 0.0)
BRIDGE = ("nearShoulder", 0.0, 0.08)
motion("glute-bridge", [
    key(reach(pose(torso=272, arms=(90, 90), head=0), FEET, limb="leg", anchor=BRIDGE), 1.4, 0.3, "Lower"),
    key(reach(pose(torso=297, arms=(90, 90), head=0), FEET, limb="leg", anchor=BRIDGE), 1.0, 0.8, "Squeeze your glutes up"),
], anchor=BRIDGE, fixed=("nearShoulder", "nearHeel"))
THRUST = ("nearShoulder", 0.0, 0.47)
motion("barbell-hip-thrust", [
    key(reach(pose(torso=232, arms=(150, 150), head=-20), (0.75, 0.0), limb="leg", anchor=THRUST), 1.4, 0.3, "Lower"),
    key(reach(pose(torso=268, arms=(150, 150), head=-20), (0.75, 0.0), limb="leg", anchor=THRUST), 1.0, 0.8, "Drive your hips up"),
], anchor=THRUST, fixed=("nearShoulder", "nearHeel"), props=[
    held("barbell", "pelvis", dy=0.12), box(-0.5, 0, 0.47, 0.4),
])
motion("back-extension", [
    key(pose(torso=130, legs=(-50, -50, 40), arms=(40, 120)), 1.2, 0.5, "Rise until in line with your legs"),
    key(pose(torso=15, legs=(-50, -50, 40), arms=(-20, 60)), 1.6, 0.3, "Lower slowly"),
], anchor=("pelvis", 0.0, 1.0), fixed=("pelvis", "nearAnkle"), props=[
    moving_pad("pelvis", 40, 0.25, dx=0.06, dy=-0.07),
    lambda m: moving_pad("nearAnkle", 40, 0.15, dx=0.06, dy=0.05),
    lambda m: frame(at(m, 0, "nearAnkle")[0], 0, 0.1, 0.9),
])
motion("cable-pull-through", [
    key(pose(arms=(-20, -20)), 1.0, 0.5, "Drive your hips forward"),
    key(pose(torso=100, legs=(20, -12), arms=(-30, -25)), 1.6, 0.3, "Hinge back, rope between your legs"),
], props=[cable(-1.3, 0.25)])

# Lunges and split squats: near leg in front, far leg behind.

def split(exercise_id, front_bottom, back_bottom, top_front=(20, 5), top_back=(-22, -40, 120), arms=(0, 0), torso=180,
          props=(), down="Lower straight down", up="Push through the front foot"):
    top = pose(near_leg=top_front, far_leg=top_back, arms=arms, torso=torso)
    bottom = pose(near_leg=front_bottom, far_leg=back_bottom, arms=arms, torso=torso)
    motion(exercise_id, [key(top, 1.2, 0.4, up), key(bottom, 1.8, 0.3, down)], props=props)


split("split-squat", (80, -10), (-15, -95, 145), top_front=(25, 0), top_back=(-22, -38, 125))
split("dumbbell-reverse-lunge", (80, -10), (-15, -95, 145), top_front=(0, 0), top_back=(0, 0, 90),
      props=[held("dumbbell", "nearHand", both=True)], down="Step back and lower", up="Push back to standing")
split("dumbbell-walking-lunge", (80, -10), (-15, -95, 145), top_front=(25, 0), top_back=(-22, -38, 125),
      props=[held("dumbbell", "nearHand", both=True)], down="Step forward and lower", up="Drive into the next step")
motion("bulgarian-split-squat", [
    key(pose(near_leg=(25, 5), far_leg=(-35, -120, 170), arms=(0, 0)), 1.2, 0.4, "Push through the front foot"),
    key(pose(torso=165, near_leg=(88, -18), far_leg=(-8, -150, 170), arms=(0, 0)), 1.8, 0.3, "Lower straight down"),
], props=[held("dumbbell", "nearHand", both=True),
          lambda m: legs_of(lambda m2: pad(at(m2, 1, "farToe")[0] - 0.25, at(m2, 1, "farToe")[1] - 0.04,
                                           at(m2, 1, "farToe")[0] + 0.1, at(m2, 1, "farToe")[1] - 0.04))(m)])
STEP = ("nearHeel", 0.0, 0.45)
motion("dumbbell-step-up", [
    key(reach(pose(near_leg=(95, -30), torso=160), (-0.25, 0.0), side="far", limb="leg", anchor=STEP, both=False), 1.0, 0.3, "Step onto the box"),
    key(pose(near_leg=(0, 0), far_leg=(5, -5), torso=180), 1.3, 0.4, "Stand tall on top"),
], anchor=STEP, props=[held("dumbbell", "nearHand", both=True), box(-0.15, 0, 0.5, 0.45)])

# Pushes. Hands are solved onto the floor, a bench or the handles.
TOES = ("nearToe", 0.0, 0.0)


def hands_down(p, x_ahead=0.0, y=0.0, anchor=TOES):
    """Hands on the floor (or at height y) under the shoulders, a little ahead."""
    sx = placed(p, frame_of(anchor))["nearShoulder"][0]
    return reach(p, (sx + x_ahead, y), anchor=anchor)


motion("push-up", [
    key(hands_down(pose(torso=113, legs=(-67, -67, 8), head=-20)), 1.0, 0.4, "Push the floor away"),
    key(hands_down(pose(torso=100, legs=(-80, -80, 8), head=-20), x_ahead=0.12), 1.6, 0.3, "Lower your chest"),
], anchor=TOES, fixed=("nearToe",))
motion("incline-push-up", [
    key(hands_down(pose(torso=128, legs=(-52, -52, 30), head=-15), y=0.45), 1.0, 0.4, "Push away"),
    key(hands_down(pose(torso=118, legs=(-62, -62, 22), head=-15), x_ahead=0.1, y=0.45), 1.6, 0.3, "Lower your chest to the bench"),
], anchor=TOES, fixed=("nearToe",), props=[
    lambda m: legs_of(lambda m2: pad(at(m2, 0, "nearHand")[0] - 0.15, 0.42, at(m2, 0, "nearHand")[0] + 0.4, 0.42))(m)])
PIKE_UP = hands_down(pose(torso=45, legs=(-45, -45, 20), head=60), x_ahead=0.05)
PIKE_DOWN = hands_down(pose(torso=62, legs=(-38, -38, 20), head=60), x_ahead=0.2)
motion("pike-push-up", [
    key(PIKE_UP, 0.5, 0.4, "Push back up"),
    key(hands_down(halfway(PIKE_UP, PIKE_DOWN), x_ahead=0.125), 0.8, 0.0, "Lower your head towards the floor"),
    key(PIKE_DOWN, 0.8, 0.3, "Lower your head towards the floor"),
    key(hands_down(halfway(PIKE_UP, PIKE_DOWN), x_ahead=0.125), 0.5, 0.0, "Push back up"),
], anchor=TOES, fixed=("nearToe",))

LIE = ("pelvis", 0.0, BENCH_HEIGHT + 0.06)


def on_bench(p):
    """Lying on a flat bench, head to the left, feet on the floor."""
    return reach(p, (0.5, 0.0), limb="leg", anchor=LIE)


def flat_bench(m):
    x = at(m, 0, "head")[0] - 0.12
    return [pad(x, BENCH_HEIGHT, 0.2, BENCH_HEIGHT), frame(x + 0.12, BENCH_HEIGHT, x + 0.12, 0), frame(0.1, BENCH_HEIGHT, 0.1, 0)]


BENCH_TOP = on_bench(pose(torso=270, arms=(180, 180)))
BENCH_BOTTOM = on_bench(pose(torso=270, arms=(20, 178)))
motion("barbell-bench-press", [
    key(BENCH_TOP, 1.0, 0.4, "Press up"),
    key(BENCH_BOTTOM, 1.8, 0.3, "Lower to your lower chest"),
], anchor=LIE, fixed=("pelvis", "nearHeel"), props=[held("barbell", "nearHand"), flat_bench, frame(-0.8, 0, -0.8, 1.4)])
motion("dumbbell-bench-press", [
    key(BENCH_TOP, 1.0, 0.4, "Press up"),
    key(BENCH_BOTTOM, 1.8, 0.3, "Lower to your chest"),
], anchor=LIE, fixed=("pelvis", "nearHeel"), props=[held("dumbbell", "nearHand"), flat_bench])
INCLINE = 220
motion("incline-dumbbell-press", [
    key(seated(torso=INCLINE, arms=(172, 172)), 1.0, 0.4, "Press up and slightly back"),
    key(seated(torso=INCLINE, arms=(30, 175)), 1.8, 0.3, "Lower to your upper chest"),
], anchor=SEAT, fixed=("pelvis", "nearHeel"), props=[
    held("dumbbell", "nearHand"),
    lambda m: pad(0.02, BENCH_HEIGHT, *[a + 0.65 * b for a, b in zip((0.02, BENCH_HEIGHT), (-0.64, 0.77))]),
    pad(-0.05, BENCH_HEIGHT, 0.35, BENCH_HEIGHT), frame(0.12, BENCH_HEIGHT, 0.12, 0),
])
motion("machine-chest-press", [
    key(seated(arms=(90, 90)), 1.0, 0.4, "Press the handles away"),
    key(seated(arms=(-10, 80)), 1.8, 0.3, "Let them come back slowly"),
], anchor=SEAT, fixed=("pelvis", "nearHeel"), props=bench_seat() + [lever(0.1, 1.6), held("handle")])
motion("dips", [
    key(pose(arms=(0, 0), legs=(-10, -40, 50), torso=172), 1.0, 0.4, "Press up"),
    key(pose(arms=(-70, 0), legs=(-10, -40, 50), torso=150), 1.6, 0.3, "Lower, leaning slightly forward"),
], anchor=("nearHand", 0.0, 1.2), fixed=("nearHand",), props=[bar(0.0, 1.17), frame(0.0, 1.17, 0.0, 0.0)])
motion("landmine-press", [
    key(pose(near_arm=(15, 160), near_leg=(10, 0), far_leg=(-15, -15, 100), torso=170), 1.0, 0.3, "Lower to your shoulder"),
    key(pose(near_arm=(130, 130), near_leg=(10, 0), far_leg=(-15, -15, 100), torso=165), 1.2, 0.4, "Press up and forward"),
], props=[lever(1.6, 0.05), held("handle")])
motion("seated-dumbbell-shoulder-press", [
    key(seated(arms=(15, 165)), 1.0, 0.3, "Lower to your shoulders"),
    key(seated(arms=(180, 180)), 1.2, 0.4, "Press overhead"),
], anchor=SEAT, fixed=("pelvis", "nearHeel"), props=[held("dumbbell", "nearHand")] + bench_seat())
motion("machine-shoulder-press", [
    key(seated(arms=(15, 165)), 1.0, 0.3, "Lower slowly"),
    key(seated(arms=(180, 180)), 1.2, 0.4, "Press overhead"),
], anchor=SEAT, fixed=("pelvis", "nearHeel"), props=bench_seat() + [lever(-0.55, 1.25), held("handle")])
motion("barbell-overhead-press", [
    key(pose(arms=(20, 170)), 1.0, 0.3, "Lower to your collarbones"),
    key(pose(arms=(180, 180)), 1.2, 0.5, "Press, head through at the top"),
], props=[held("barbell", "nearHand")])

# Pulls

ROW_HINGE = dict(torso=110, legs=(25, -12))
motion("barbell-bent-over-row", [
    key(pose(arms=(0, 0), **ROW_HINGE), 1.4, 0.3, "Lower with control"),
    key(pose(arms=(-55, 35), **ROW_HINGE), 1.0, 0.4, "Pull to your belly"),
], props=[held("barbell", "nearHand")])
ONE_ARM = pose(torso=95, near_leg=(10, -5))
ONE_ARM = reach(ONE_ARM, (placed(ONE_ARM, frame_of())["pelvis"][0] + 0.1, 0.45), side="far", limb="leg", both=False)
ONE_ARM = reach(ONE_ARM, (placed(ONE_ARM, frame_of())["nearShoulder"][0] + 0.05, 0.45), side="far", both=False)
motion("one-arm-dumbbell-row", [
    key(pose(ONE_ARM, near_arm=(0, 0)), 1.4, 0.3, "Lower with control"),
    key(pose(ONE_ARM, near_arm=(-60, 35)), 1.0, 0.4, "Pull to your hip"),
], props=[held("dumbbell", "nearHand"),
          lambda m: legs_of(lambda m2: pad(at(m2, 0, "farKnee")[0] - 0.3, 0.42, at(m2, 0, "farHand")[0] + 0.15, 0.42))(m)])
motion("chest-supported-dumbbell-row", [
    key(pose(torso=135, legs=(5, -5, 100), arms=(0, 0)), 1.4, 0.3, "Lower with control"),
    key(pose(torso=135, legs=(5, -5, 100), arms=(-55, 40)), 1.0, 0.4, "Pull your elbows back"),
], props=[held("dumbbell", "nearHand"),
          lambda m: pad(at(m, 0, "pelvis")[0] + 0.1, at(m, 0, "pelvis")[1] + 0.02,
                        at(m, 0, "nearShoulder")[0] + 0.12, at(m, 0, "nearShoulder")[1] - 0.06),
          lambda m: frame(at(m, 0, "pelvis")[0] + 0.15, 0, at(m, 0, "pelvis")[0] + 0.15, at(m, 0, "pelvis")[1])])
FLOOR_SEAT = ("pelvis", 0.0, 0.1)
motion("seated-cable-row", [
    key(pose(torso=172, legs=(100, 80, 175), arms=(85, 85)), 1.4, 0.3, "Let your arms straighten"),
    key(pose(torso=180, legs=(100, 80, 175), arms=(-20, 95)), 1.0, 0.4, "Row to your belly, chest up"),
], anchor=FLOOR_SEAT, fixed=("pelvis",), props=[cable(1.25, 0.3), held("handle"), pad(-0.15, 0.04, 0.25, 0.04)])
motion("machine-row", [
    key(seated(arms=(85, 85)), 1.4, 0.3, "Let your arms straighten"),
    key(seated(arms=(-35, 95)), 1.0, 0.4, "Pull your elbows back"),
], anchor=SEAT, fixed=("pelvis", "nearHeel"), props=bench_seat(back=False) + [pad(0.3, 0.75, 0.3, 1.15), lever(0.85, 0.3), held("handle")])
INVERTED = ("nearHeel", 0.0, 0.0)
# Chest to the bar at the top; the bottom is the body angle that leaves the arms straight.
ROW_TOP = pose(torso=125, legs=(-55, -55, 150), head=10)
_shoulder = placed(ROW_TOP, frame_of(INVERTED))["nearShoulder"]
INVERTED_BAR = (round(_shoulder[0] + 0.1, 3), round(_shoulder[1] + 0.12, 3))


def straight_arms_torso():
    # Flatter bodies hang further from the bar.
    lo, hi = 90.0, 125.0
    for _ in range(60):
        mid = (lo + hi) / 2
        sh = placed(pose(ROW_TOP, torso=mid, legs=(mid - 180, mid - 180, 150)), frame_of(INVERTED))["nearShoulder"]
        d = math.dist(sh, INVERTED_BAR)
        lo, hi = (lo, mid) if d < 0.6 else (mid, hi)
    return round((lo + hi) / 2, 1)


_t = straight_arms_torso()
ROW_BOTTOM = reach(pose(ROW_TOP, torso=_t, legs=(_t - 180, _t - 180, 150)), INVERTED_BAR, anchor=INVERTED)
ROW_TOP = reach(ROW_TOP, INVERTED_BAR, anchor=INVERTED)

def row_at(t):
    return reach(halfway_by(ROW_BOTTOM, ROW_TOP, t), INVERTED_BAR, anchor=INVERTED)


def halfway_by(a, b, t):
    return {k: a[k] + (b[k] - a[k]) * t for k in a}


_up = steps(row_at, 0, 1, 6, 1.0, "Pull your chest to the bar")
_down = steps(row_at, 1, 0, 6, 1.4, "Lower until your arms are straight")
_up[-1]["hold"], _down[-1]["hold"] = 0.4, 0.3
motion("inverted-row", _up + _down, anchor=INVERTED, fixed=("nearHand", "nearHeel"),
       props=[bar(*INVERTED_BAR), frame(INVERTED_BAR[0], INVERTED_BAR[1], INVERTED_BAR[0], 0.0)])
motion("face-pull", [
    key(pose(arms=(90, 90), near_leg=(8, 0), far_leg=(-8, -8, 95)), 1.4, 0.3, "Arms out straight"),
    key(pose(arms=(95, 195), near_leg=(8, 0), far_leg=(-8, -8, 95)), 1.0, 0.5, "Pull to your face, elbows high"),
], props=[cable(1.3, 1.65), held("handle")])
motion("lat-pulldown", [
    key(seated(torso=170, arms=(175, 175)), 1.5, 0.3, "Let the bar rise"),
    key(seated(torso=165, arms=(10, 170)), 1.0, 0.4, "Pull to your upper chest"),
], anchor=SEAT, fixed=("pelvis", "nearHeel"), props=[
    cable(0.15, 2.35), held("handle")] + bench_seat(back=False) + [moving_pad("nearKnee", 90, 0.12, dy=0.07)])
HANG = pose(arms=(180, 180), legs=(-5, -15, 60))
PULL_TOP = pose(HANG, arms=(25, 178))
for exercise_id, label in (("pull-up", "Pull your chest to the bar"), ("chin-up", "Pull your chin over the bar"),
                           ("band-assisted-pull-up", "Pull up, the band helping")):
    motion(exercise_id, [
        key(HANG, 1.6, 0.3, "Lower all the way"),
        key(PULL_TOP, 1.1, 0.4, label),
    ], anchor=("nearHand", 0.0, 2.25), fixed=("nearHand",),
        props=[bar(0.0, 2.25)] + ([band("nearHand", "nearKnee")] if "band" in exercise_id else []))

# Arms and shoulders

motion("dumbbell-biceps-curl", [
    key(pose(arms=(0, 0)), 1.5, 0.3, "Lower slowly"),
    key(pose(arms=(10, 150)), 1.0, 0.4, "Curl, elbows still"),
], props=[held("dumbbell", "nearHand")])
motion("hammer-curl", [
    key(pose(arms=(0, 0)), 1.5, 0.3, "Lower slowly"),
    key(pose(arms=(10, 145)), 1.0, 0.4, "Curl, thumbs up"),
], props=[held("dumbbell", "nearHand")])
motion("cable-triceps-pushdown", [
    key(pose(torso=172, arms=(-5, 110)), 1.4, 0.3, "Let your hands rise"),
    key(pose(torso=172, arms=(-5, -5)), 1.0, 0.4, "Push down, elbows at your sides"),
], props=[cable(0.32, 2.2), held("handle")])
motion("overhead-dumbbell-triceps-extension", [
    key(pose(arms=(175, 175)), 1.0, 0.4, "Straighten your arms"),
    key(pose(arms=(175, 330)), 1.6, 0.3, "Lower behind your head"),
], props=[held("dumbbell", "nearHand")])
FRONT = ("nearAnkle", 0.09, 0.0)
motion("dumbbell-lateral-raise", [
    key(pose(arms=(10, 12)), 1.6, 0.3, "Lower slowly"),
    key(pose(arms=(85, 88)), 1.0, 0.3, "Raise to shoulder height"),
], view="front", anchor=FRONT, fixed=("nearAnkle",), props=[held("dumbbell", "nearHand", both=True)])
# Arms pointing at the camera are drawn short.
motion("band-pull-apart", [
    key(pose(arms=(90, 90), nearUpperArmScale=0.2, nearForearmScale=0.25, farUpperArmScale=0.2, farForearmScale=0.25), 1.3, 0.3, "Hands together in front"),
    key(pose(arms=(90, 90)), 1.0, 0.5, "Pull the band apart"),
], view="front", anchor=FRONT, fixed=("nearAnkle",), props=[band("farHand", "nearHand")])
SIT_FRONT = ("pelvis", 0.0, 0.62)
motion("pec-deck-fly", [
    key(pose(legs=(8, 0), arms=(90, 180), nearThighScale=0.2, farThighScale=0.2), 1.5, 0.3, "Open slowly"),
    key(pose(legs=(8, 0), arms=(90, 180), nearThighScale=0.2, farThighScale=0.2, nearUpperArmScale=0.45, farUpperArmScale=0.45), 1.0, 0.4, "Squeeze the pads together"),
], view="front", anchor=SIT_FRONT, fixed=("pelvis",), props=[
    moving_pad("nearWrist", 0, 0.3), moving_pad("farWrist", 0, 0.3), pad(-0.25, 0.56, 0.25, 0.56)])
motion("straight-arm-pulldown", [
    key(pose(torso=160, legs=(10, 0), arms=(150, 150)), 1.4, 0.3, "Let your arms rise"),
    key(pose(torso=160, legs=(10, 0), arms=(-5, -5)), 1.0, 0.4, "Sweep your hands to your thighs"),
], props=[cable(0.75, 2.2), held("handle")])
HIGH_SEAT = ("pelvis", 0.0, 0.62)
motion("leg-extension", [
    key(pose(legs=(90, 0, 90), arms=(0, 30), torso=172), 1.5, 0.3, "Lower slowly"),
    key(pose(legs=(90, 85, 170), arms=(0, 30), torso=172), 1.0, 0.4, "Straighten your knees"),
], anchor=HIGH_SEAT, fixed=("pelvis",), props=[
    pad(-0.06, 0.56, 0.4, 0.56), pad(-0.09, 0.58, -0.12, 1.2), frame(0.1, 0.56, 0.1, 0),
    moving_pad("nearAnkle", 0, 0.12, dx=0.06),
])
FACE_DOWN = ("pelvis", 0.0, 0.72)
motion("lying-leg-curl", [
    key(pose(torso=90, legs=(-90, -90, -180), arms=(120, 150), head=-80), 1.5, 0.3, "Lower slowly"),
    key(pose(torso=90, legs=(-90, -170, -100), arms=(120, 150), head=-80), 1.0, 0.4, "Curl your heels up"),
], anchor=FACE_DOWN, fixed=("pelvis",), props=[
    pad(-0.8, 0.64, 0.65, 0.64), frame(-0.6, 0.64, -0.6, 0), frame(0.45, 0.64, 0.45, 0),
    moving_pad("nearAnkle", 90, 0.12, dy=0.06),
])
BALL = ("nearToe", 0.17, 0.0)
motion("bodyweight-calf-raise", [
    key(STAND, 1.4, 0.3, "Lower your heels"),
    key(pose(nearFoot=45, farFoot=45), 0.9, 0.6, "Rise onto your toes"),
], anchor=BALL, fixed=("nearToe",))
motion("standing-calf-raise", [
    key(pose(arms=(20, 165)), 1.4, 0.3, "Lower your heels"),
    key(pose(arms=(20, 165), nearFoot=45, farFoot=45), 0.9, 0.6, "Rise onto your toes"),
], anchor=BALL, fixed=("nearToe",), props=[moving_pad("nearShoulder", 90, 0.22, dy=0.05)])

# Carries: walking on the spot.
WALK_A = pose(near_leg=(22, 5, 95), far_leg=(-18, -28, 110))
WALK_B = pose(near_leg=(-18, -28, 110), far_leg=(22, 5, 95))
for exercise_id, both, label in (("farmers-carry", True, "Walk tall, shoulders down"),
                                 ("suitcase-carry", False, "Walk tall, don't lean")):
    motion(exercise_id, [key(WALK_A, 0.5, 0.0, label), key(WALK_B, 0.5, 0.0, label)],
           anchor=("pelvis", 0.0, 0.9), fixed=(), props=[held("dumbbell", "nearHand", both=both)])

# Core

PLANK = solve(pose(legs=(-83, -83, 8), arms=(0, 90), head=-15), "torso", "nearElbow", 1, 0.03, 92, 120, anchor=TOES)
motion("front-plank", [
    key(PLANK, 1.0, 2.5, "Hold a straight line"),
    key(PLANK, 0.1, 0.0, "Brace and breathe"),
], anchor=TOES, fixed=("nearToe", "nearElbow"))


def side_plank(torso, legs=None):
    """On the near forearm (drawn short: it points at the camera), feet stacked. `legs` is the legs'
    angle on screen; by default in line with the body."""
    p = pose(torso=torso, near_arm=(0, 90), far_arm=(0, 0), nearForearmScale=0.25)
    world = torso - 180 if legs is None else legs
    p["nearThigh"] = p["nearShin"] = world
    p["farThigh"] = p["farShin"] = 2 * (torso - 180) - world
    p["farUpperArm"] = p["farForearm"] = 2 * (torso - 180) - 180  # top arm to the ceiling
    return p


SIDE = ("nearElbow", 0.0, 0.03)
HIGH = side_plank(solve(side_plank(110), "torso", "nearAnkle", 1, 0.04, 95, 130, anchor=SIDE, view="front")["torso"])


def sagging(torso):
    lo, hi = -120.0, -30.0
    for _ in range(60):
        mid = (lo + hi) / 2
        y = placed(side_plank(torso, mid), frame_of(SIDE, "front"))["nearAnkle"][1]
        # Turning the legs further back (more negative) lifts the feet.
        lo, hi = (lo, mid) if y < 0.04 else (mid, hi)
    return side_plank(torso, round((lo + hi) / 2, 1))


LOW = sagging(HIGH["torso"] + 14)
_t0, _t1 = LOW["torso"], HIGH["torso"]
_up = steps(lambda t: HIGH if t == _t1 else sagging(t), _t0, _t1, 4, 1.0, "Lift your hips into a line")
_down = steps(sagging, _t1, _t0, 4, 1.0, "Lower your hips")
_up[-1]["hold"], _down[-1]["hold"] = 2.0, 0.3
motion("side-plank", _up + _down, view="front", anchor=SIDE, fixed=("nearElbow",))
KNEES = ("nearKnee", 0.0, 0.03)


def wheel_at(p, x):
    return reach(p, (x, 0.1), anchor=KNEES)


motion("ab-wheel-rollout", [
    key(wheel_at(pose(torso=140, legs=(15, -90, -100), head=-30), 0.5), 1.1, 0.4, "Pull back with your abs"),
    key(wheel_at(pose(torso=105, legs=(-55, -90, -100), head=-60), 1.05), 1.8, 0.3, "Roll out, back flat"),
], anchor=KNEES, fixed=("nearKnee",), props=[held("abWheel", "nearHand")])
BACK = ("pelvis", 0.0, 0.1)
TABLETOP = pose(torso=270, arms=(180, 180), legs=(180, 90, 180))
motion("dead-bug", [
    key(TABLETOP, 1.2, 0.3, "Back to the start"),
    key(pose(TABLETOP, near_arm=(268, 268), far_leg=(98, 98, 180)), 1.6, 0.4, "Reach opposite arm and leg away"),
], anchor=BACK, fixed=("pelvis",))
ALL_FOURS = ("nearKnee", 0.0, 0.03)


def on_all_fours(p):
    sx = placed(p, frame_of(ALL_FOURS))["nearShoulder"][0]
    return reach(p, (sx, 0.0), anchor=ALL_FOURS)


FOURS = on_all_fours(pose(torso=90, legs=(0, -90, 180), head=-80))
motion("bird-dog", [
    key(FOURS, 1.2, 0.3, "Back to all fours"),
    key(pose(FOURS, far_arm=(90, 90), far_leg=(-90, -90, 180)), 1.5, 0.8, "Reach opposite arm and leg long"),
], anchor=ALL_FOURS, fixed=("nearKnee", "nearHand"))
motion("pallof-press", [
    key(pose(arms=(10, 150), legs=(8, 0)), 1.2, 0.3, "Bring your hands to your chest"),
    key(pose(arms=(90, 90), legs=(8, 0)), 1.0, 1.0, "Press out and resist the twist"),
], props=[held("handle")])

# Mobility

motion("cat-cow", [
    key(on_all_fours(pose(torso=82, legs=(0, -90, 180), head=-120)), 1.6, 0.5, "Drop your belly, look up"),
    key(on_all_fours(pose(torso=98, legs=(0, -90, 180), head=-45)), 1.6, 0.5, "Round your back, chin in"),
], anchor=ALL_FOURS, fixed=("nearKnee",))
LUNGE = pose(torso=120, near_leg=(80, -5), far_leg=(-65, -75, 20))
LUNGE = reach(LUNGE, (0.12, 0.0), side="far", limb="arm", both=False)
LUNGE = reach(LUNGE, (0.12, 0.0), side="near", limb="arm", both=False)
motion("worlds-greatest-stretch", [
    key(LUNGE, 1.4, 0.5, "Hands down inside your front foot"),
    key(pose(LUNGE, far_arm=(180, 180)), 1.4, 1.0, "Rotate and reach up"),
], fixed=("nearHeel", "nearToe"))
# 90/90 from the side: the front shin and back thigh point across, so they're drawn short.
NINETY = pose(near_leg=(90, 90, 180), far_leg=(-90, -90, -90), nearShinScale=0.35, farThighScale=0.35, arms=(20, 20))
motion("hip-90-90", [
    key(pose(NINETY, torso=180), 1.6, 0.6, "Sit tall"),
    key(pose(NINETY, torso=135, arms=(70, 70)), 1.6, 1.0, "Lean over your front shin"),
], anchor=("pelvis", 0.0, 0.1), fixed=("pelvis",))
# Open book, seen from above: lying on your side, knees bent, the top arm opening over to the floor behind.
TOP = ("pelvis", 0.0, 0.8)
BOOK = pose(torso=270, legs=(180, 90, 180), arms=(180, 180), head=0)
motion("thoracic-open-book", [
    key(BOOK, 1.4, 0.5, "Back to the start"),
    key(pose(BOOK, farUpperArmScale=0.2, farForearmScale=0.2), 0.9, 0.0, "Open your top arm"),
    key(pose(BOOK, far_arm=(0, 0), head=-60), 0.9, 1.0, "Follow it with your eyes"),
], view="top", anchor=TOP, fixed=("pelvis",), floor=False)


# Rehab. Mostly small, slow movements and holds; durations follow the cues.

def lying(**kw):
    """On the back, head to the left, knees bent with feet flat."""
    return reach(pose(**{"torso": 270, "arms": (90, 90), **kw}), (0.72, 0.0), limb="leg", anchor=BRIDGE)


motion("supine-pelvic-tilt", [
    key(lying(torso=268), 1.5, 1.0, "Flatten your lower back into the floor"),
    key(lying(torso=273), 1.5, 0.5, "Let it arch slightly"),
], anchor=BRIDGE, fixed=("nearShoulder", "nearHeel"))
ON_BACK = ("pelvis", 0.0, 0.1)
CURL = reach(pose(torso=270, arms=(85, 85), far_leg=(90, 90, 180)), (0.5, 0.0), limb="leg", both=False, anchor=ON_BACK)
motion("mcgill-curl-up", [
    key(CURL, 1.2, 0.5, "Lower slowly"),
    key(pose(CURL, torso=262, head=-10), 1.0, 2.0, "Lift your head and shoulders a little and hold"),
], anchor=ON_BACK, fixed=("pelvis",))
FLOOR_SIT = ("pelvis", 0.0, 0.1)
LONG_SIT = pose(torso=170, legs=(90, 90, 180), arms=(-10, -10))
motion("quad-set", [
    key(LONG_SIT, 0.8, 0.5, "Relax"),
    key(pose(LONG_SIT, nearThigh=92, nearShin=93, nearFoot=165), 0.6, 3.0, "Tighten your thigh, press your knee down"),
], anchor=FLOOR_SIT, fixed=("pelvis",))
SLR = reach(pose(torso=270, arms=(85, 85), near_leg=(90, 90, 180)), (0.5, 0.0), side="far", limb="leg", both=False, anchor=ON_BACK)
motion("straight-leg-raise", [
    key(SLR, 1.6, 0.5, "Lower slowly"),
    key(pose(SLR, nearThigh=135, nearShin=135, nearFoot=225), 1.2, 1.0, "Lift your straight leg"),
], anchor=ON_BACK, fixed=("pelvis",))
HEEL = pose(torso=270, arms=(85, 85), legs=(90, 90, 180))
motion("heel-slide", [
    key(HEEL, 1.8, 0.5, "Slide it back out"),
    key(reach(HEEL, (0.45, 0.05), limb="leg", both=False, anchor=ON_BACK), 1.8, 0.5, "Slide your heel towards you"),
], anchor=ON_BACK, fixed=("pelvis",))
motion("wall-sit", [
    key(pose(legs=(80, -5), arms=(0, 0)), 1.5, 0.3, "Slide down the wall"),
    key(pose(legs=(90, 0), arms=(0, 0)), 1.0, 4.0, "Hold, knees over your ankles"),
], props=[lambda m: frame(at(m, 1, "pelvis")[0] - 0.07, 0, at(m, 1, "pelvis")[0] - 0.07, 2.0)])
motion("banded-terminal-knee-extension", [
    key(pose(near_leg=(18, -18), far_leg=(-15, -15, 100)), 1.2, 0.3, "Let the band bend your knee"),
    key(pose(near_leg=(0, 0), far_leg=(-15, -15, 100)), 0.8, 1.0, "Straighten your knee fully"),
], props=[cable(0.9, 0.5, to="nearKnee"), frame(0.9, 0.0, 0.9, 0.9)])
STEP_DOWN = ("nearHeel", 0.0, 0.2)
motion("lateral-step-down", [
    key(pose(near_leg=(0, 0), far_leg=(20, 20, 90)), 1.2, 0.4, "Press back up"),
    key(reach(pose(torso=165, near_leg=(60, -25), arms=(60, 60)), (0.42, 0.02), side="far", limb="leg", both=False, anchor=STEP_DOWN), 1.8, 0.3, "Lower your heel to the floor"),
], anchor=STEP_DOWN, props=[box(-0.1, 0, 0.36, 0.2)])
LEAN = pose(torso=100, legs=(15, -5), near_arm=(-12, -12))
LEAN = reach(LEAN, (placed(LEAN, frame_of())["nearShoulder"][0] + 0.25, 0.75), side="far", both=False)
motion("pendulum", [
    key(LEAN, 1.0, 0.0, "Let your arm swing gently"),
    key(pose(LEAN, nearUpperArm=12, nearForearm=12), 1.0, 0.0, "Small, relaxed circles"),
], props=[lambda m: legs_of(lambda m2: pad(at(m2, 0, "farHand")[0] - 0.15, 0.72, at(m2, 0, "farHand")[0] + 0.25, 0.72))(m)])
# External rotations from the front: a forearm pointing at the camera is drawn short.
ROT_IN = dict(arms=(0, 90), nearForearmScale=0.25, farForearmScale=0.25)
motion("isometric-external-rotation", [
    key(pose(**ROT_IN), 0.6, 0.5, "Relax"),
    key(pose(**dict(ROT_IN, nearForearmScale=0.35)), 0.6, 4.0, "Press the back of your hand out into the frame"),
], view="front", anchor=FRONT, fixed=("nearAnkle",),
    props=[lambda m: frame(at(m, 1, "nearHand")[0] + 0.03, 0, at(m, 1, "nearHand")[0] + 0.03, 2.1)])
motion("band-external-rotation", [
    key(pose(**ROT_IN), 1.5, 0.3, "Let it come back slowly"),
    key(pose(arms=(0, 90), farForearmScale=0.25), 1.0, 0.5, "Rotate your forearm out"),
], view="front", anchor=FRONT, fixed=("nearAnkle",), props=[cable(-0.6, 1.08)])


def side_lying(near_arm=(90, 90), far_arm=270, near_leg=(90, 90), far_leg=(90, 90), **kw):
    """Lying on the far side, seen from the front: head to the left, the near (top) side up.
    Angles are as they look on screen; the far side's are converted."""
    p = pose(**{"torso": 270, **kw})
    tilt = 2 * (270 - 180)
    p["nearUpperArm"], p["nearForearm"] = near_arm
    p["farUpperArm"] = p["farForearm"] = tilt - far_arm
    p["nearThigh"], p["nearShin"] = near_leg
    p["farThigh"], p["farShin"] = tilt - far_leg[0], tilt - far_leg[1]
    return p


SIDE_LIE = ("pelvis", 0.0, 0.2)
motion("side-lying-external-rotation", [
    key(side_lying(near_arm=(90, 180), nearForearmScale=0.25), 1.5, 0.3, "Lower slowly"),
    key(side_lying(near_arm=(90, 180)), 1.0, 0.5, "Rotate the weight up, elbow on your side"),
], view="front", anchor=SIDE_LIE, fixed=("pelvis",), props=[held("dumbbell", "nearHand")])
WALL = 0.25
motion("scapular-wall-slide", [
    key(pose(arms=(56.4, 180), torso=180), 1.6, 0.4, "Slide back down"),
    key(pose(arms=(123.6, 180), torso=180), 1.6, 0.4, "Slide your forearms up the wall"),
], props=[lambda m: frame(at(m, 0, "nearShoulder")[0] + WALL + 0.045, 0, at(m, 0, "nearShoulder")[0] + WALL + 0.045, 2.2)])
CHAIR = pose(torso=178, near_leg=(90, 90, 160), far_leg=(90, 0, 90), arms=(-10, -10))
motion("ankle-alphabet", [
    key(pose(CHAIR, nearFoot=140), 0.7, 0.0, "Trace the alphabet with your toes"),
    key(pose(CHAIR, nearFoot=200), 0.7, 0.0, "Trace the alphabet with your toes"),
    key(pose(CHAIR, nearFoot=170), 0.6, 0.0, "Trace the alphabet with your toes"),
], anchor=SEAT, fixed=("pelvis",), props=bench_seat(back=False))
WALL_X = 0.55
KNEE_WALL = reach(pose(near_leg=(12, -12), far_leg=(-25, -25, 115), torso=172), (-0.55, 0.0), side="far", limb="leg", both=False)
motion("knee-to-wall", [
    key(reach(KNEE_WALL, (WALL_X, 1.3), anchor=("nearHeel", 0.0, 0.0)), 1.2, 0.3, "Ease back"),
    key(reach(reach(pose(KNEE_WALL, near_leg=(48, -38)), (-0.55, 0.0), side="far", limb="leg", both=False), (WALL_X, 1.25)), 1.5, 1.0, "Knee to the wall, heel down"),
], props=[frame(WALL_X + 0.02, 0, WALL_X + 0.02, 2.0)])
TOWEL = reach(pose(torso=160, legs=(90, 90, 180)), (0.62, 0.33), anchor=FLOOR_SIT)
motion("towel-calf-stretch", [
    key(TOWEL, 1.2, 0.5, "Ease off"),
    key(pose(TOWEL, nearFoot=200, farFoot=200), 1.5, 2.5, "Pull your toes towards you"),
], anchor=FLOOR_SIT, fixed=("pelvis",), props=[band("nearHand", "nearToe")])
motion("banded-ankle-eversion", [
    key(pose(CHAIR, nearFoot=170), 1.2, 0.3, "Back slowly"),
    key(pose(CHAIR, nearFoot=150), 0.8, 0.5, "Turn the sole of your foot out"),
], anchor=SEAT, fixed=("pelvis",), props=bench_seat(back=False) + [cable(0.95, 0.15, to="nearToe")])
motion("single-leg-balance", [
    key(pose(far_leg=(60, -10), arms=(15, 15), torso=178), 1.5, 0.0, "Stand tall on one leg"),
    key(pose(far_leg=(60, -10), arms=(15, 15), torso=182), 1.5, 0.0, "Small corrections at the ankle"),
])
motion("single-leg-calf-raise", [
    key(pose(far_leg=(-10, -80, 150)), 1.6, 0.3, "Lower slowly"),
    key(pose(far_leg=(-10, -80, 150), nearFoot=45), 0.9, 0.5, "Rise onto the ball of your foot"),
], anchor=BALL, fixed=("nearToe",))
CLAM = side_lying(near_arm=(90, 90), far_arm=270, near_leg=(100, 75), far_leg=(100, 75),
                  nearThighScale=0.5, farThighScale=0.5)
_ankle = placed(CLAM, frame_of(SIDE_LIE, "front"))["farAnkle"]
motion("side-lying-clamshell", [
    key(CLAM, 1.4, 0.3, "Close slowly"),
    key(reach(pose(CLAM, nearThigh=160, nearThighScale=0.6), _ankle, limb="leg", both=False, anchor=SIDE_LIE, view="front"), 1.0, 0.8, "Open your top knee, feet together"),
], view="front", anchor=SIDE_LIE, fixed=("pelvis",))
ABDUCT = side_lying(near_arm=(90, 90), far_arm=270, near_leg=(90, 90), far_leg=(120, 50))
motion("side-lying-hip-abduction", [
    key(ABDUCT, 1.5, 0.3, "Lower slowly"),
    key(pose(ABDUCT, nearThigh=125, nearShin=125), 1.0, 0.6, "Lift your top leg, slightly back"),
], view="front", anchor=SIDE_LIE, fixed=("pelvis",))
motion("chin-tuck", [
    key(pose(head=12), 1.0, 0.5, "Relax"),
    key(pose(head=-8, torso=181), 1.0, 2.0, "Draw your chin straight back"),
])
_head = placed(pose(), frame_of())["head"]
motion("neck-isometric", [
    key(reach(pose(), (_head[0] + 0.12, _head[1]), both=False), 0.8, 0.5, "Relax"),
    key(reach(pose(), (_head[0] + 0.12, _head[1]), both=False), 0.4, 4.0, "Press into your hand, head still"),
])
FOREARM_REST = reach(pose(CHAIR, near_leg=(90, 0, 90), near_arm=(20, 90)), (0.5, 0.52), both=False, anchor=SEAT)
motion("wrist-extensor-isometric", [
    key(FOREARM_REST, 0.6, 0.5, "Relax"),
    key(FOREARM_REST, 0.3, 4.0, "Hold the weight still, wrist level"),
], anchor=SEAT, fixed=("pelvis",), props=bench_seat(back=False) + [held("dumbbell", "nearHand")])
motion("eccentric-wrist-extension", [
    key(FOREARM_REST, 0.8, 0.3, "Help it back up with your other hand"),
    key(pose(FOREARM_REST, nearWristBend=-60), 3.0, 0.3, "Lower slowly by bending your wrist"),
], anchor=SEAT, fixed=("pelvis",), props=bench_seat(back=False) + [held("dumbbell", "nearHand")])


def build():
    library = [e for name in ("exercises.json", "rehab.json") for e in json.loads((RESOURCES / name).read_text())["exercises"]]
    ids = {e["id"] for e in library}
    problems = []
    for missing in sorted(ids - MOTIONS.keys()):
        problems.append(f"{missing}: no motion")
    for extra in sorted(MOTIONS.keys() - ids):
        problems.append(f"{extra}: motion for an exercise that isn't in the library")
    for exercise_id, m in sorted(MOTIONS.items()):
        problems += check(exercise_id, m)
    return library, problems


def compact(m):
    """Only the angles that differ from standing, rounded; props flattened."""
    out = {"view": m["view"], "anchor": m["anchor"], "keyframes": []}
    if m.get("floor") is False:
        out["floor"] = False
    if m["fixed"]:
        out["fixed"] = m["fixed"]
    for k in m["keyframes"]:
        p = {a: round(v, 1) for a, v in k["pose"].items() if abs(v - DEFAULT_POSE[a]) > 1e-6}
        entry = {"pose": p, "duration": k["duration"], "hold": k["hold"]}
        if "label" in k:
            entry["label"] = k["label"]
        out["keyframes"].append(entry)
    props = []
    for p in m["props"]:
        props += p if isinstance(p, list) else [p]
    if props:
        out["props"] = props
    return out


def write():
    for m in MOTIONS.values():
        flat = []
        for p in m["props"]:
            if callable(p):
                p = p(m)
            flat += p if isinstance(p, list) else [p]
        m["props"] = flat
    library, problems = build()
    if problems:
        print("\n".join(problems), file=sys.stderr)
    data = {"version": 1, "lengths": LENGTHS, "motions": {k: compact(MOTIONS[k]) for k in sorted(MOTIONS)}}
    (RESOURCES / "motions.json").write_text(json.dumps(data, indent=1, ensure_ascii=False) + "\n")
    # Where every point is at a few moments, for the Swift tests to compare against.
    samples = {}
    for exercise_id in sorted(MOTIONS):
        # From the file's rounded values, as the app reads them.
        stored = data["motions"][exercise_id]
        m = dict(MOTIONS[exercise_id], keyframes=[dict(k, pose={**DEFAULT_POSE, **k["pose"]}) for k in stored["keyframes"]])
        total = cycle(m)
        samples[exercise_id] = [
            {"time": round(total * f, 4), "points": {k: [round(x, 4), round(y, 4)] for k, (x, y) in placed(pose_at(m, total * f), m).items()}}
            for f in (0.0, 0.37, 0.71)
        ]
    SAMPLES.parent.mkdir(parents=True, exist_ok=True)
    SAMPLES.write_text(json.dumps(samples, separators=(",", ":")) + "\n")
    return library, problems


if __name__ == "__main__":
    library, problems = write()
    if "--preview" in sys.argv:
        from preview import write_preview
        write_preview(sys.argv[sys.argv.index("--preview") + 1], library, MOTIONS)
    print(f"{len(MOTIONS)} motions, {len(problems)} problems")
    sys.exit(1 if problems else 0)
