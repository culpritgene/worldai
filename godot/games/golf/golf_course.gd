class_name GolfCourse
extends RefCounted
## The whole course as geometry: ground height and surface anywhere, built from
## the layout in the world state. Physics, walking and rendering all read this,
## so what you see is what the ball hits and what feet stand on.
##
## Map coordinates are metres: (along, right), which in 3D is
## Vector3(right, height, -along). Each hole also has its own frame, used when
## talking to the World and to its laws: along runs from the tee (0) to where
## the cup first was, right is to the right of that line.

const CELL := 2.0
const TEE_RADIUS := 3.5
const BUCKET := 24.0
const SURFACES: PackedStringArray = ["rough", "fairway", "green", "sand", "water", "ice", "rubber", "tee",
	"mud", "gravel", "lava", "boost", "deep_rough"]  # the shader counts on this order
const OBJECTS: PackedStringArray = ["tree", "rock", "wall", "bumper", "log", "ramp", "fan", "windmill", "portal"]
## grip: rolling friction. bounce: speed kept against the ground. slide: speed kept along it.
## power: how much of a full shot this lie allows.
const SURFACE := {
	"rough": {"grip": 0.42, "bounce": 0.22, "slide": 0.60, "power": 0.85},
	"fairway": {"grip": 0.22, "bounce": 0.30, "slide": 0.62, "power": 1.0},
	"green": {"grip": 0.075, "bounce": 0.24, "slide": 0.72, "power": 1.0},
	"sand": {"grip": 1.1, "bounce": 0.05, "slide": 0.30, "power": 0.6},
	"water": {"grip": 1.0, "bounce": 0.0, "slide": 0.0, "power": 1.0},
	"ice": {"grip": 0.018, "bounce": 0.45, "slide": 0.97, "power": 0.9},
	"rubber": {"grip": 0.22, "bounce": 0.96, "slide": 0.95, "power": 1.0},
	"tee": {"grip": 0.22, "bounce": 0.30, "slide": 0.62, "power": 1.0},
	"mud": {"grip": 1.6, "bounce": 0.02, "slide": 0.12, "power": 0.55},
	"gravel": {"grip": 0.45, "bounce": 0.50, "slide": 0.80, "power": 0.75},
	"lava": {"grip": 1.0, "bounce": 0.0, "slide": 0.0, "power": 1.0},
	"boost": {"grip": 0.10, "bounce": 0.35, "slide": 0.90, "power": 1.0},
	"deep_rough": {"grip": 0.85, "bounce": 0.10, "slide": 0.35, "power": 0.6},
}
const SURFACE_NOTES := {
	"mud": "stops a ball dead", "gravel": "bounces it off in odd directions", "lava": "burns it: costs what water costs", "water": "swallows it",
	"boost": "a belt that drives a rolling ball along its arrows", "deep_rough": "grabs ball and club", "ice": "hardly slows it", "rubber": "bounces it high", "sand": "kills distance",
}
const RAMP_RISE := 0.45     # height of a ramp per metre of its length
const FAN_TOP := 28.0       # how high the wind of a fan reaches
const HUB := 0.70           # height of a windmill's axle, and length of its blades, per metre of its height
const BLADE := 0.75

## How the game plays, unless the layout says otherwise under "play" (GolfRules.HARD_PLAY does).
## reach: how far clubs send a ball. capture: the fastest ball the cup takes, in m/s.
## lip: a ball that crosses the edge of the cup must be slower. wind_climbs: more wind higher up.
const PLAY := {"reach": 1.0, "green_grip": 0.075, "cup_radius": 0.4, "capture": 7.0, "lip": false, "wind_climbs": false}

const GREEN := {"surface": "green"}
const TEE := {"surface": "tee"}
const FAIRWAY := {"surface": "fairway"}
const ROUGH := {"surface": "rough"}

var layout: Dictionary
var play: Dictionary = PLAY
var low: Vector2   # corners of the map
var high: Vector2
## The hole in play.
var hole: Dictionary
var tee: Vector2
var cup: Vector2
var axis: float    # direction of the hole's own frame
var paints: Array[Dictionary] = []   # in the order they were laid; later wins
var objects: Array[Dictionary] = []
var columns: int
var rows: int
var _heights := PackedFloat32Array()
var _buckets: Dictionary = {}        # Vector2i -> Array of objects that may touch that square
var _areas: Array[Dictionary] = []   # per hole: bounding circle and shapes, ready for lookups


static func build(p_layout: Dictionary, hole_index: int = 0) -> GolfCourse:
	var c := GolfCourse.new()
	c.layout = p_layout
	c.play = PLAY.merged(p_layout.get("play", {}), true)
	c.low = Vector2(p_layout["low"][0], p_layout["low"][1])
	c.high = Vector2(p_layout["high"][0], p_layout["high"][1])
	for h: Dictionary in p_layout["holes"]:
		var line := PackedVector2Array()
		for p: Array in h["fairway"]:
			line.append(_v(p))
		var a := _v(h["tee"])
		var b := _v(h["green"])
		c._areas.append({"tee": a, "green": b, "green_radius": float(h["green_radius"]), "line": line, "half": float(h["fairway_half_width"]),
			"centre": (a + b) * 0.5, "reach": a.distance_to(b) * 0.5 + 45.0})
	for f: Dictionary in p_layout["features"]:
		if f["op"] == "paint":
			c.paints.append(f)
		elif f["op"] == "place":
			c.objects.append(f)
			c._bucket(f)
	c._build_heights()
	c.set_hole(hole_index)
	return c


## Flat fairway without any hazard, for club charts and tests: tee at 0, cup straight ahead.
static func flat(length: float, green_radius: float = 1.0, p_play: Dictionary = {}) -> GolfCourse:
	return build({"play": p_play, "low": [-20.0, -60.0], "high": [length + 60.0, 60.0], "land_seed": 1, "relief": 0.0, "features": [], "holes": [
		{"par": 3, "tee": [0.0, 0.0], "cup": [length, 0.0], "green": [length, 0.0], "green_radius": green_radius, "green_tilt": 0.0,
			"fairway": [[-10.0, 0.0], [length + 40.0, 0.0]], "fairway_half_width": 55.0}]})


func set_hole(index: int) -> void:
	hole = layout["holes"][index]
	tee = _v(hole["tee"])
	cup = _v(hole["cup"])
	axis = (_v(hole["green"]) - tee).angle()


func green_centre() -> Vector2:
	return _v(hole["green"])


static func _v(a: Array) -> Vector2:
	return Vector2(a[0], a[1])


static func to_3d(along: float, height_m: float, right: float) -> Vector3:
	return Vector3(right, height_m, -along)


static func to_map(p: Vector3) -> Vector2:
	return Vector2(-p.z, p.x)


func on_ground(p: Vector2) -> Vector3:
	return Vector3(p.y, height(p.x, p.y), -p.x)


## From the hole's own frame to the map, and back.
func from_hole(p: Vector2) -> Vector2:
	return tee + p.rotated(axis)


func to_hole(p: Vector2) -> Vector2:
	return (p - tee).rotated(-axis)


func inside(along: float, right: float) -> bool:
	return along >= low.x and along <= high.x and right >= low.y and right <= high.y


func height(along: float, right: float) -> float:
	var x := clampf((along - low.x) / CELL, 0.0, rows - 1.001)
	var y := clampf((right - low.y) / CELL, 0.0, columns - 1.001)
	var i := int(x)
	var j := int(y)
	var fx := x - i
	var fy := y - j
	var k := i * columns + j
	return lerpf(lerpf(_heights[k], _heights[k + 1], fy), lerpf(_heights[k + columns], _heights[k + columns + 1], fy), fx)


## Uphill gradient (d height / d along, d height / d right).
func slope(along: float, right: float) -> Vector2:
	var e := 0.5
	return Vector2(height(along + e, right) - height(along - e, right), height(along, right + e) - height(along, right - e)) / (2.0 * e)


func surface(along: float, right: float) -> String:
	return patch(along, right)["surface"]


## Ground that takes a ball away, and that nobody can stand in.
static func swallows_ball(kind: String) -> bool:
	return kind in ["water", "lava"]


## Rolling friction here.
func grip(kind: String) -> float:
	return play["green_grip"] if kind == "green" else SURFACE[kind]["grip"]


static func blade_angle(clock: float) -> float:
	return clock * 0.9


## The push of all fans at a point, as a direction on the map. up: metres above the ground.
func fan_wind(pos: Vector3, up: float) -> Vector2:
	var sum := Vector2.ZERO
	for o: Dictionary in objects_near(pos.x, pos.z):
		if o["object"] == "fan" and up < FAN_TOP and Vector2(pos.x - o["along"], pos.z - o["right"]).length() < float(o["size"]):
			sum += Vector2.from_angle(deg_to_rad(o.get("toward_deg", 0.0)))
	return sum


## The surface here, with the paint that made it, if any: {"surface", "toward_deg"?, ...}.
func patch(along: float, right: float) -> Dictionary:
	var p := Vector2(along, right)
	for i in range(paints.size() - 1, -1, -1):
		var f := paints[i]
		var dx: float = along - f["along"]
		var dy: float = right - f["right"]
		if dx * dx + dy * dy <= f["radius"] * f["radius"]:
			return f
	var found := ROUGH
	for a in _areas:
		if p.distance_to(a["centre"]) > a["reach"]:
			continue
		if p.distance_to(a["green"]) <= a["green_radius"]:
			return GREEN
		if p.distance_to(a["tee"]) <= TEE_RADIUS:
			return TEE
		if found == ROUGH and line_distance(a["line"], p) <= a["half"]:
			found = FAIRWAY
	return found


static func line_distance(line: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in line.size() - 1:
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])))
	return best


func portal_at(p: Vector2) -> bool:
	return exit_from(p) != Vector2.INF


## Where a portal at this point leads, or Vector2.INF when there is none.
func exit_from(p: Vector2, share: float = 1.0) -> Vector2:
	for o: Dictionary in objects_near(p.x, p.y):
		if o["object"] == "portal":
			var a := Vector2(o["along"], o["right"])
			var b := Vector2(o["exit_along"], o["exit_right"])
			if p.distance_to(a) < float(o["size"]) * share:
				return b
			if p.distance_to(b) < float(o["size"]) * share:
				return a
	return Vector2.INF


## Objects that could be within a few metres of this point.
func objects_near(along: float, right: float) -> Array:
	return _buckets.get(Vector2i(floori(along / BUCKET), floori(right / BUCKET)), [])


func _bucket(o: Dictionary) -> void:
	var r := reach_of(o) + 1.0
	var places := [Vector2(o["along"], o["right"])]
	if o["object"] == "portal":
		places.append(Vector2(o["exit_along"], o["exit_right"]))
	for p: Vector2 in places:
		for i in range(floori((p.x - r) / BUCKET), floori((p.x + r) / BUCKET) + 1):
			for j in range(floori((p.y - r) / BUCKET), floori((p.y + r) / BUCKET) + 1):
				var here: Array = _buckets.get_or_add(Vector2i(i, j), [])
				if not here.has(o):
					here.append(o)


## How far from its centre an object can touch something.
static func reach_of(o: Dictionary) -> float:
	match o["object"]:
		"tree": return float(o["size"]) * 0.32
		"wall", "log": return float(o["size"]) * 0.5 + 0.5
		"ramp": return float(o["size"]) * 0.7
		"windmill": return float(o["size"]) * 0.75
	return float(o["size"])


## Can a person stand here?
func walkable(p: Vector2) -> bool:
	if not inside(p.x, p.y) or swallows_ball(surface(p.x, p.y)):
		return false
	for o: Dictionary in objects_near(p.x, p.y):
		var d := p - Vector2(o["along"], o["right"])
		match o["object"]:
			"tree":
				if d.length() < float(o["size"]) * 0.05 + 0.4:
					return false
			"ramp", "portal":
				pass
			"fan", "windmill":
				if d.length() < (0.9 if o["object"] == "fan" else float(o["size"]) * 0.09 + 0.5):
					return false
			"wall", "log":
				var t := d.rotated(-deg_to_rad(o.get("angle_deg", 0.0)))
				if absf(t.y) < float(o["size"]) * 0.5 + 0.4 and absf(t.x) < 0.8:
					return false
			_:
				if d.length() < float(o["size"]) + 0.4:
					return false
	return true


func cell_position(i: int, j: int) -> Vector2:
	return Vector2(i * CELL + low.x, j * CELL + low.y)


func cell_height(i: int, j: int) -> float:
	return _heights[clampi(i, 0, rows - 1) * columns + clampi(j, 0, columns - 1)]


## Order matters: rolling land, then level tees and greens, then what the World
## raised or lowered, then ponds, which are always level.
func _build_heights() -> void:
	rows = int((high.x - low.x) / CELL) + 1
	columns = int((high.y - low.y) / CELL) + 1
	_heights.resize(rows * columns)
	var relief: float = layout["relief"]
	if relief <= 0.0:
		_heights.fill(0.0)
	else:
		var noise := FastNoiseLite.new()
		noise.seed = int(layout["land_seed"])
		noise.frequency = 0.009
		noise.fractal_octaves = 2
		for i in rows:
			for j in columns:
				_heights[i * columns + j] = noise.get_noise_2d(i * CELL + low.x, j * CELL + low.y) * relief
	for h: Dictionary in layout["holes"]:
		var green := _v(h["green"])
		var level := height(green.x, green.y)
		var tilt: float = h["green_tilt"]
		var r: float = h["green_radius"]
		var wave: Array = h.get("green_wave", [0.0, 1.0, 0.0])  # height of the swells, metres between them, direction
		var run := Vector2.from_angle(wave[2]) * TAU / float(wave[1])
		_blend(green, r + 2.0, r + 14.0, func(p: Vector2) -> float:
			return level + (p.x - green.x) * tilt * 0.6 + (p.y - green.y) * tilt + float(wave[0]) * sin((p - green).dot(run)))
		var t := _v(h["tee"])
		var tee_level := height(t.x, t.y) + 0.5
		_blend(t, TEE_RADIUS + 1.0, TEE_RADIUS + 9.0, func(_p: Vector2) -> float: return tee_level)
	for f: Dictionary in layout["features"]:
		if f["op"] == "raise":
			var c := Vector2(f["along"], f["right"])
			_around(c, f["radius"], func(k: int, _p: Vector2, d: float) -> void:
				if d < f["radius"]:
					_heights[k] += float(f["height"]) * (0.5 + 0.5 * cos(d / float(f["radius"]) * PI)))
	for f in paints:
		if swallows_ball(f["surface"]):
			var c := Vector2(f["along"], f["right"])
			var level := height(c.x, c.y) - 0.5
			_blend(c, maxf(f["radius"] - 2.0, 0.5), f["radius"] + 8.0, func(_p: Vector2) -> float: return level)


func _around(centre: Vector2, radius: float, change: Callable) -> void:
	for i in range(maxi(0, floori((centre.x - radius - low.x) / CELL)), mini(rows - 1, ceili((centre.x + radius - low.x) / CELL)) + 1):
		for j in range(maxi(0, floori((centre.y - radius - low.y) / CELL)), mini(columns - 1, ceili((centre.y + radius - low.y) / CELL)) + 1):
			var p := cell_position(i, j)
			change.call(i * columns + j, p, p.distance_to(centre))


## Ground takes the height want(p) within `inner`, and eases back to what it was at `outer`.
func _blend(centre: Vector2, inner: float, outer: float, want: Callable) -> void:
	_around(centre, outer, func(k: int, p: Vector2, d: float) -> void:
		if d < outer:
			_heights[k] = lerpf(want.call(p), _heights[k], smoothstep(inner, outer, d)))
