class_name GolfCourse
extends RefCounted
## One hole as geometry: ground height and surface anywhere, built from the
## hole's data in the world state. Physics and rendering both read this, so what
## you see is what the ball hits.
##
## Course coordinates are metres: `along` runs from the tee towards where the
## cup first was, `right` is to the right of that line. In 3D that is
## Vector3(right, height, -along).

const CELL := 2.0
const HALF_WIDTH := 60.0
const BACK := 24.0
const BEYOND := 40.0
const TEE_RADIUS := 4.0
const SURFACES: PackedStringArray = ["rough", "fairway", "green", "sand", "water", "ice", "rubber", "tee"]
const OBJECTS: PackedStringArray = ["tree", "rock", "wall", "bumper"]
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
}

var hole: Dictionary
var length: float
var cup: Vector2
var paints: Array[Dictionary] = []   # in the order they were laid; later wins
var objects: Array[Dictionary] = []
var columns: int
var rows: int
var _heights := PackedFloat32Array()


static func build(p_hole: Dictionary) -> GolfCourse:
	var c := GolfCourse.new()
	c.hole = p_hole
	c.length = p_hole["length"]
	c.cup = Vector2(p_hole["cup"][0], p_hole["cup"][1])
	for f: Dictionary in p_hole["features"]:
		if f["op"] == "paint":
			c.paints.append(f)
		elif f["op"] == "place":
			c.objects.append(f)
	c._build_heights()
	return c


static func to_3d(along: float, height: float, right: float) -> Vector3:
	return Vector3(right, height, -along)


func inside(along: float, right: float) -> bool:
	return along >= -BACK and along <= length + BEYOND and absf(right) <= HALF_WIDTH


func height(along: float, right: float) -> float:
	var x := clampf((along + BACK) / CELL, 0.0, rows - 1.001)
	var y := clampf((right + HALF_WIDTH) / CELL, 0.0, columns - 1.001)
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
	var p := Vector2(along, right)
	for i in range(paints.size() - 1, -1, -1):
		var f := paints[i]
		if p.distance_squared_to(Vector2(f["along"], f["right"])) <= f["radius"] * f["radius"]:
			return f["surface"]
	if p.distance_to(green_centre()) <= hole["green_radius"]:
		return "green"
	if p.length() <= TEE_RADIUS:
		return "tee"
	if fairway_distance(p) <= hole["fairway_half_width"]:
		return "fairway"
	return "rough"


func green_centre() -> Vector2:
	return Vector2(hole["green"][0], hole["green"][1])


## Distance to the fairway's centre line (a polyline that starts beyond the tee).
func fairway_distance(p: Vector2) -> float:
	var line: Array = hole["fairway"]
	var best := INF
	for i in line.size() - 1:
		var a := Vector2(line[i][0], line[i][1])
		var b := Vector2(line[i + 1][0], line[i + 1][1])
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
	return best


func cell_position(i: int, j: int) -> Vector2:
	return Vector2(i * CELL - BACK, j * CELL - HALF_WIDTH)


func cell_height(i: int, j: int) -> float:
	return _heights[clampi(i, 0, rows - 1) * columns + clampi(j, 0, columns - 1)]


## Order matters: rolling land, then level tee and green, then what the world
## raised or lowered, then ponds, which are always level.
func _build_heights() -> void:
	rows = int((length + BACK + BEYOND) / CELL) + 1
	columns = int(2.0 * HALF_WIDTH / CELL) + 1
	_heights.resize(rows * columns)
	var noise := FastNoiseLite.new()
	noise.seed = int(hole["land_seed"])
	noise.frequency = 0.011
	noise.fractal_octaves = 2
	var relief: float = hole["relief"]
	var green := green_centre()
	var green_h := noise.get_noise_2dv(green) * relief
	var tee_h := noise.get_noise_2d(0, 0) * relief + 0.6
	var moves: Array[Dictionary] = []
	for f: Dictionary in hole["features"]:
		if f["op"] == "raise":
			moves.append(f)
	for i in rows:
		for j in columns:
			var p := cell_position(i, j)
			var h := noise.get_noise_2dv(p) * relief
			var tilt := (p.x - green.x) * 0.012 + (p.y - green.y) * float(hole["green_tilt"])
			h = lerpf(green_h + tilt, h, smoothstep(hole["green_radius"] + 2.0, hole["green_radius"] + 14.0, p.distance_to(green)))
			h = lerpf(tee_h, h, smoothstep(TEE_RADIUS + 1.0, TEE_RADIUS + 9.0, p.length()))
			for f in moves:
				var d := p.distance_to(Vector2(f["along"], f["right"])) / float(f["radius"])
				if d < 1.0:
					h += float(f["height"]) * (0.5 + 0.5 * cos(d * PI))
			_heights[i * columns + j] = h
	for f in paints:
		if f["surface"] != "water":
			continue
		var centre := Vector2(f["along"], f["right"])
		var r: float = f["radius"]
		var level := height(f["along"], f["right"])
		for i in rows:
			for j in columns:
				var d := cell_position(i, j).distance_to(centre)
				if d < r + 8.0:
					var k := i * columns + j
					_heights[k] = lerpf(level - 0.5, _heights[k], smoothstep(r - 2.0, r + 8.0, d))
