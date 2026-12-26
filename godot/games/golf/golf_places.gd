class_name GolfPlaces
extends WaiWorldQuery
## Where golfers are and how to walk between places on the course.

const CELL := 3.0

var bodies: Dictionary = {}  # golfer -> GolfBody
var course: GolfCourse
var ball_of: Callable        # golfer -> Vector2 on the map
var creature_of := func(_name: String) -> GolfCreature: return null
var _grid: AStarGrid2D
var _last_seen: Dictionary = {}


func set_course(c: GolfCourse) -> void:
	if c == course:
		return
	course = c
	for b: GolfBody in bodies.values():
		b.course = c
	_grid = AStarGrid2D.new()
	_grid.region = Rect2i(0, 0, int((c.high.x - c.low.x) / CELL), int((c.high.y - c.low.y) / CELL))
	_grid.cell_size = Vector2(CELL, CELL)
	_grid.offset = c.low + Vector2(CELL, CELL) * 0.5
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_grid.update()
	for f in c.paints:
		if GolfCourse.swallows_ball(f["surface"]):
			_block(Vector2(f["along"], f["right"]), float(f["radius"]) + 1.0)
	for o in c.objects:
		_block(Vector2(o["along"], o["right"]), maxf(1.6, GolfCourse.reach_of(o)) if o["object"] != "tree" else 1.6, o["object"] in ["wall", "log"])


## thin: could slip between two cells' middles, so look around each middle too.
func _block(centre: Vector2, radius: float, thin: bool = false) -> void:
	var a := _cell(centre - Vector2(radius, radius) - Vector2(CELL, CELL))
	var b := _cell(centre + Vector2(radius, radius) + Vector2(CELL, CELL))
	for i in range(a.x, b.x + 1):
		for j in range(a.y, b.y + 1):
			var p := _grid.get_point_position(Vector2i(i, j))
			if p.distance_to(centre) <= radius + CELL and (not course.walkable(p) or (thin and _tight(p))):
				_grid.set_point_solid(Vector2i(i, j))


func _tight(p: Vector2) -> bool:
	for i in 8:
		if not course.walkable(p + Vector2.from_angle(i * TAU / 8.0) * CELL * 0.45):
			return true
	return false


func _cell(p: Vector2) -> Vector2i:
	var c := Vector2i(((p - course.low) / CELL).floor())
	return c.clamp(Vector2i.ZERO, _grid.region.size - Vector2i.ONE)


## Besides golfers, one can name the tee, the cup, each ball ("birdie_ball") and
## each creature the World wrote.
func has_entity(id: String) -> bool:
	return bodies.has(id) or creature_of.call(id) != null or id in ["tee", "cup"] or (id.ends_with("_ball") and bodies.has(id.trim_suffix("_ball")))


func position_of(id: String) -> Vector3:
	if id == "tee":
		return course.on_ground(course.tee)
	if id == "cup":
		return course.on_ground(course.cup)
	if id.ends_with("_ball"):
		return course.on_ground(ball_of.call(id.trim_suffix("_ball")))
	var c: GolfCreature = creature_of.call(id)
	if c:
		_last_seen[id] = c.at
	if _last_seen.has(id):  # also when it has just vanished
		return course.on_ground(_last_seen[id])
	return (bodies[id] as GolfBody).position


func path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var a := GolfCourse.to_map(from)
	var b := GolfCourse.to_map(to)
	var points := PackedVector2Array([a])
	if not _clear(a, b):
		points.append_array(_grid.get_point_path(_open(_cell(a)), _open(_cell(b)), true))
	if course.walkable(b):
		points.append(b)
	var out := PackedVector3Array([course.on_ground(a)])
	var i := 0
	while i < points.size() - 1:  # skip every corner that can be cut
		var j := mini(points.size() - 1, i + 14)
		while j > i + 1 and not _clear(points[i], points[j]):
			j -= 1
		out.append(course.on_ground(points[j]))
		i = j
	return out


## The nearest open cell: people do stand right beside trees.
func _open(c: Vector2i) -> Vector2i:
	for r in 6:
		for i in range(-r, r + 1):
			for j in range(-r, r + 1):
				var q := c + Vector2i(i, j)
				if _grid.is_in_boundsv(q) and not _grid.is_point_solid(q):
					return q
	return c


func _clear(a: Vector2, b: Vector2) -> bool:
	var n := int(a.distance_to(b) / 0.8) + 1
	for i in range(1, n):
		if not course.walkable(a.lerp(b, float(i) / n)):
			return false
	return true
