"""The stick figure behind the exercise animations: poses, forward kinematics and checks.

Mirrors Packages/SinewKit/Sources/SinewKit/Motion/ExerciseMotion.swift. Keep the two in step: the
Swift tests check the generated motions.json with the same rules as `check` below.

Coordinates are metres for a 1.75 m person: x forward (the way the figure faces in the side view, or
the figure's left in the front view), y up, floor at y = 0.

Every segment angle is absolute, in degrees, measured from straight down and positive towards the
front: 0 hangs down, 90 points forward, 180 points up, negative values point backwards.
"""

import math

LENGTHS = {
    "torso": 0.50,  # pelvis to shoulders
    "neck": 0.08,
    "headRadius": 0.11,
    "upperArm": 0.30,
    "forearm": 0.26,
    "hand": 0.08,
    "thigh": 0.44,
    "shin": 0.43,
    "foot": 0.17,  # ankle to toe
    "heel": 0.05,  # ankle back to heel
    "shoulderHalfWidth": 0.18,  # front view only
    "hipHalfWidth": 0.09,
}

ANGLES = [
    "torso", "head",
    "nearUpperArm", "nearForearm", "farUpperArm", "farForearm",
    "nearThigh", "nearShin", "nearFoot", "farThigh", "farShin", "farFoot",
]

# Limbs pointing towards or away from the camera look shorter: these scale a segment's length.
WRISTS = ["nearWristBend", "farWristBend"]  # the hand's angle from the forearm's line, positive upwards when the palm faces down

SCALES = [
    "nearUpperArmScale", "nearForearmScale", "farUpperArmScale", "farForearmScale",
    "nearThighScale", "nearShinScale", "farThighScale", "farShinScale",
]
ANGLES = ANGLES + WRISTS + SCALES

DEFAULT_POSE = {
    "torso": 180, "head": 0,
    "nearUpperArm": 0, "nearForearm": 0, "farUpperArm": 0, "farForearm": 0,
    "nearThigh": 0, "nearShin": 0, "nearFoot": 90, "farThigh": 0, "farShin": 0, "farFoot": 90,
    **{k: 0 for k in WRISTS},
    **{k: 1.0 for k in SCALES},
}

POINTS = [
    "pelvis", "nearHip", "farHip", "nearShoulder", "farShoulder", "neck", "head",
    "nearElbow", "nearWrist", "nearHand", "farElbow", "farWrist", "farHand",
    "nearKnee", "nearAnkle", "nearHeel", "nearToe", "farKnee", "farAnkle", "farHeel", "farToe",
]


def direction(angle):
    a = math.radians(angle)
    return (math.sin(a), -math.cos(a))


def add(p, v, length=1.0):
    return (p[0] + v[0] * length, p[1] + v[1] * length)


def angle_of(v):
    """The angle of a vector, in the convention above."""
    return math.degrees(math.atan2(v[0], -v[1]))


def points(pose, view="side"):
    """Every named point, with the pelvis at the origin."""
    L = LENGTHS
    pelvis = (0.0, 0.0)
    up = direction(pose["torso"])
    shoulders = add(pelvis, up, L["torso"])
    if view == "front":
        # Perpendicular to the spine, towards the figure's near (left-of-screen-right) side.
        side = (up[1], -up[0])
        near_shoulder, far_shoulder = add(shoulders, side, L["shoulderHalfWidth"]), add(shoulders, side, -L["shoulderHalfWidth"])
        near_hip, far_hip = add(pelvis, side, L["hipHalfWidth"]), add(pelvis, side, -L["hipHalfWidth"])
        tilt = 2 * (pose["torso"] - 180)

        def far(angle):
            return tilt - angle
    else:
        near_shoulder = far_shoulder = shoulders
        near_hip = far_hip = pelvis

        def far(angle):
            return angle

    neck = add(shoulders, up, L["neck"])
    head = add(neck, direction(pose["torso"] + pose["head"]), L["headRadius"])
    out = {"pelvis": pelvis, "nearHip": near_hip, "farHip": far_hip, "nearShoulder": near_shoulder,
           "farShoulder": far_shoulder, "neck": neck, "head": head}

    for side, shoulder, hip, conv in (("near", near_shoulder, near_hip, lambda a: a), ("far", far_shoulder, far_hip, far)):
        ua, fa = conv(pose[side + "UpperArm"]), conv(pose[side + "Forearm"])
        elbow = add(shoulder, direction(ua), L["upperArm"] * pose[side + "UpperArmScale"])
        wrist = add(elbow, direction(fa), L["forearm"] * pose[side + "ForearmScale"])
        hand = add(wrist, direction(conv(pose[side + "Forearm"] + pose[side + "WristBend"])), L["hand"] * pose[side + "ForearmScale"])
        th, sh = conv(pose[side + "Thigh"]), conv(pose[side + "Shin"])
        knee = add(hip, direction(th), L["thigh"] * pose[side + "ThighScale"])
        ankle = add(knee, direction(sh), L["shin"] * pose[side + "ShinScale"])
        if view == "front":
            # Feet point at the viewer: a short stub, turned out.
            toe, heel = add(ankle, direction(conv(90)), 0.06), ankle
        else:
            foot = direction(pose[side + "Foot"])
            toe, heel = add(ankle, foot, L["foot"]), add(ankle, foot, -L["heel"])
        out.update({side + "Elbow": elbow, side + "Wrist": wrist, side + "Hand": hand,
                    side + "Knee": knee, side + "Ankle": ankle, side + "Heel": heel, side + "Toe": toe})
    return out


def placed(pose, motion):
    """Points moved so the motion's anchor point sits where the motion pins it."""
    pts = points(pose, motion["view"])
    name, (ax, ay) = motion["anchor"]["point"], motion["anchor"]["at"]
    dx, dy = ax - pts[name][0], ay - pts[name][1]
    return {k: (x + dx, y + dy) for k, (x, y) in pts.items()}


def lerp_pose(a, b, t):
    return {k: a[k] + (b[k] - a[k]) * t for k in ANGLES}


def ease(t):
    return t * t * (3 - 2 * t)


def cycle(motion):
    return sum(k["duration"] + k["hold"] for k in motion["keyframes"])


def pose_at(motion, time):
    """The pose `time` seconds into the loop: each keyframe is reached over its duration, then held."""
    frames = motion["keyframes"]
    t = time % cycle(motion)
    for i, frame in enumerate(frames):
        previous = frames[i - 1]["pose"]
        if t < frame["duration"]:
            return lerp_pose(previous, frame["pose"], ease(t / frame["duration"]))
        t -= frame["duration"]
        if t < frame["hold"]:
            return frame["pose"]
        t -= frame["hold"]
    return frames[-1]["pose"]


# Checks, shared with the Swift tests.

def wrapped(angle):
    """The same angle in -180..<180."""
    return (angle + 180) % 360 - 180


FLOOR_TOLERANCE = 0.04
FIXED_TOLERANCE = 0.06


def check(exercise_id, motion):
    problems = []
    frames = motion["keyframes"]
    if len(frames) < 2:
        problems.append("needs at least two keyframes")
    for i, frame in enumerate(frames):
        pose = frame["pose"]
        # Joints only bend one way in the side view; seen from the front or above they can look either way.
        for side in (("near", "far") if motion["view"] == "side" else ()):
            knee = wrapped(pose[side + "Thigh"] - pose[side + "Shin"])
            if not -5 <= knee <= 165:
                problems.append(f"keyframe {i}: {side} knee bends the wrong way ({knee:.0f}°)")
            elbow = wrapped(pose[side + "Forearm"] - pose[side + "UpperArm"])
            if not -5 <= elbow <= 165:
                problems.append(f"keyframe {i}: {side} elbow bends the wrong way ({elbow:.0f}°)")
        if frame["duration"] <= 0 or frame["hold"] < 0:
            problems.append(f"keyframe {i}: duration must be positive and hold not negative")
    # Sample the loop: nothing goes through the floor, and fixed points stay put.
    steps = 48
    first = placed(frames[0]["pose"], motion)
    for s in range(steps):
        pts = placed(pose_at(motion, cycle(motion) * s / steps), motion)
        low = min(y for _, y in pts.values())
        if motion.get("floor", True) and low < -FLOOR_TOLERANCE:
            name = min(pts, key=lambda k: pts[k][1])
            problems.append(f"{name} goes {-low:.2f} m through the floor at {s}/{steps}")
            break
        for name in motion.get("fixed", []):
            dist = math.dist(pts[name], first[name])
            if dist > FIXED_TOLERANCE:
                problems.append(f"{name} should stay put but moves {dist:.2f} m at {s}/{steps}")
                break
    return [f"{exercise_id}: {p}" for p in problems]
