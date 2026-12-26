class_name GolfPhysics
extends RefCounted
## Clubs, and what they do to a ball. fly() plays one stroke from launch to rest
## on an empty course: deterministic, without a scene and in milliseconds, so
## club charts, tests and the scripted golfer can rehearse with the same flight
## that GolfDirector runs in the match.

const TRACK_HZ := 15.0

## response is chosen so that distance grows in proportion to power, rolling included:
## speed = full speed * power ^ response.
## spin and bend: how much of the chosen spin and curve this club can give a ball.
## lies: the share of a full shot from bad ground, where it differs from GolfCourse.SURFACE.
const CLUBS := {
	"driver": {"speed": 66.0, "loft": 14.0, "response": 0.69, "spin": 0.35, "bend": 1.0,
		"lies": {"rough": 0.65, "deep_rough": 0.35, "sand": 0.25, "gravel": 0.5, "mud": 0.3, "ice": 0.8}},
	"wood3": {"speed": 60.0, "loft": 18.0, "response": 0.67, "spin": 0.45, "bend": 0.9,
		"lies": {"rough": 0.75, "deep_rough": 0.45, "sand": 0.35, "gravel": 0.6, "mud": 0.4}},
	"iron5": {"speed": 54.0, "loft": 22.0, "response": 0.66, "spin": 0.6, "bend": 0.75, "lies": {}},
	"iron8": {"speed": 44.0, "loft": 33.0, "response": 0.65, "spin": 0.8, "bend": 0.55, "lies": {"deep_rough": 0.7}},
	"wedge": {"speed": 32.0, "loft": 50.0, "response": 0.61, "spin": 1.0, "bend": 0.35,
		"lies": {"rough": 0.95, "deep_rough": 0.8, "sand": 0.75, "mud": 0.7}},
	"sand_wedge": {"speed": 25.0, "loft": 60.0, "response": 0.58, "spin": 1.0, "bend": 0.25,
		"lies": {"rough": 1.0, "deep_rough": 0.95, "sand": 1.0, "gravel": 0.9, "mud": 0.85}},
	"putter": {"speed": 8.5, "loft": 0.0, "response": 0.5, "spin": 0.0, "bend": 0.0, "lies": {"gravel": 0.6, "deep_rough": 0.5}},
}
const CLUB_NAMES: PackedStringArray = ["driver", "wood3", "iron5", "iron8", "wedge", "sand_wedge", "putter"]
const CLUB_NOTES := {
	"driver": "longest, bends most, hopeless off bad ground", "wood3": "a little shorter and kinder than the driver", "iron5": "low and long, sound from most lies",
	"iron8": "higher, stops sooner", "wedge": "high, short, full spin", "sand_wedge": "highest and shortest; the club for sand, mud and deep rough", "putter": "rolls only, no spin or curve",
}

## How far a club strays when the match is hard: times config aim_error_deg and power_error.
const WILD := {"driver": 2.0, "wood3": 1.7, "iron5": 1.4, "iron8": 1.2, "wedge": 1.0, "sand_wedge": 1.0, "putter": 0.6}

## Multipliers the world can change. 1.0 is normal.
const NORMAL := {"gravity": 1.0, "bounce": 1.0, "grip": 1.0, "club_power": 1.0}


## How much of a full shot this club gives from this ground.
static func lie_power(club: String, surface: String) -> float:
	return (CLUBS[club]["lies"] as Dictionary).get(surface, GolfCourse.SURFACE[surface]["power"])


## How much harder than an easy stroke this one is to control: a wild club, more
## than 80% power, bad ground, and spin or curve all add to it.
static func risk(shot: Dictionary, surface: String) -> float:
	var shaped := maxf(absf(shot.get("spin", 0.0)), absf(shot.get("curve", 0.0)))
	return float(WILD[shot["club"]]) * (1.0 + 3.0 * maxf(0.0, float(shot["power"]) - 0.8)) * (1.0 + 1.5 * (1.0 - lie_power(shot["club"], surface))) * (1.0 + 0.5 * shaped)


## env: {wind: [along, right], physics: {...}, laws: [...], cup_radius, facts: {strokes, behind}, clock}
## Returns what GolfFlight.report() says at the end.
static func fly(course: GolfCourse, from: Vector2, shot: Dictionary, env: Dictionary) -> Dictionary:
	var f := GolfFlight.stroke(course, from, shot, env)
	while f.outcome == "":
		f.advance()
	return f.report()


## Where each club lands and stops on flat fairway in still air, under the physics
## in force. Every golfer gets this chart.
static func club_chart(phys: Dictionary, play: Dictionary = {}) -> Dictionary:
	var flat := GolfCourse.flat(380.0, 1.0, play)
	var env := {"wind": [0.0, 0.0], "physics": phys, "laws": [], "cup_radius": 0.0, "facts": {}}
	var chart := {}
	for club in CLUB_NAMES:
		if club == "putter":
			var speed: float = CLUBS[club]["speed"] * sqrt(float(phys["club_power"]))
			var brake: float = flat.grip("green") * GolfFlight.G * float(phys["gravity"]) * float(phys["grip"])
			chart[club] = {"carry": 0, "total": snappedf(speed * speed / (2.0 * brake), 0.1)}
			continue
		var r := fly(flat, Vector2.ZERO, {"club": club, "aim_deg": 0.0, "power": 1.0}, env)
		chart[club] = {"carry": roundi(r["carry"]), "total": roundi(r["end"][0])}
	return chart


## How a full shot changes with full backspin and full curve on flat fairway, for the briefs.
static func shaping_chart(phys: Dictionary, play: Dictionary = {}) -> Dictionary:
	var flat := GolfCourse.flat(380.0, 1.0, play)
	var env := {"wind": [0.0, 0.0], "physics": phys, "laws": [], "cup_radius": 0.0, "facts": {}}
	var chart := {}
	for club in CLUB_NAMES:
		if club == "putter":
			continue
		var shot := {"club": club, "aim_deg": 0.0, "power": 1.0}
		var back := fly(flat, Vector2.ZERO, shot.merged({"spin": 1.0}), env)
		var top := fly(flat, Vector2.ZERO, shot.merged({"spin": -1.0}), env)
		var bent := fly(flat, Vector2.ZERO, shot.merged({"curve": 1.0}), env)
		chart[club] = {"backspin": [roundi(back["carry"]), roundi(back["end"][0])], "topspin": [roundi(top["carry"]), roundi(top["end"][0])], "curve_m": roundi(bent["end"][1])}
	return chart
