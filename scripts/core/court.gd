class_name Court
extends RefCounted
## Half-court geometry, in feet. x = sideline to sideline (0..50),
## y = baseline (0, hoop side) to the half-court line (47).

const W := 50.0
const H := 47.0

const HOOP := Vector2(25.0, 5.25)      # rim centre, 63" from the baseline
const BACKBOARD_Y := 4.0
const RIM_R := 0.75

const THREE_R := 23.75                  # NBA arc around the hoop
const CORNER_X := 22.0                  # straight corner segment, from the hoop centre
const CORNER_Y := 14.2                  # where the corner line meets the arc

const PAINT_W := 16.0
const PAINT_D := 19.0
const FT := Vector2(25.0, 19.0)
const FT_R := 6.0
const RESTRICT_R := 4.0

const CHECK := Vector2(25.0, 43.5)      # "check the ball" spot at the top of the key
const LANE_SIDE := 25.0

## Offensive spacing seeds (relative to the hoop) used by the AI.
const SPOTS := [
	Vector2(25.0, 33.0),
	Vector2(8.0, 27.0),
	Vector2(42.0, 27.0),
	Vector2(5.0, 12.0),
	Vector2(45.0, 12.0),
	Vector2(25.0, 24.0),
	Vector2(14.0, 37.0),
	Vector2(36.0, 37.0),
]

static func is_three(shoot_from: Vector2) -> bool:
	if shoot_from.y < CORNER_Y and absf(shoot_from.x - LANE_SIDE) >= CORNER_X:
		return true
	return shoot_from.distance_to(HOOP) > THREE_R

static func in_bounds(p: Vector2, margin: float = 0.0) -> bool:
	return p.x >= -margin and p.x <= W + margin and p.y >= -margin and p.y <= H + margin

static func clamp_in_bounds(p: Vector2, margin: float = 0.0) -> Vector2:
	return Vector2(clampf(p.x, -margin, W + margin), clampf(p.y, -margin, H + margin))

static func dist_to_hoop(p: Vector2) -> float:
	return p.distance_to(HOOP)

## Point straight "up the floor" (towards the hoop) from `from`.
static func towards_hoop(from: Vector2) -> Vector2:
	return (HOOP - from).normalized()

## Free-space check: is `p` far enough from every opponent to shoot comfortably?
static func openness(p: Vector2, opponents: Array, radius: float) -> float:
	var worst := 99.0
	for o in opponents:
		if o is Vector2:
			worst = minf(worst, p.distance_to(o))
		elif "pos" in o:
			worst = minf(worst, p.distance_to(o.pos))
	return worst
