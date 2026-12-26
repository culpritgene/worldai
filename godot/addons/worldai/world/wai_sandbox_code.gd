class_name WaiSandboxCode
extends RefCounted
## Runs small programs an AI wrote, without ever handing them to the engine.
##
## The language looks like GDScript: top-level `var`s, `func`s, if/elif/else,
## for, while, break, continue, return. It is parsed and run here, step by step,
## so a program can use only what is listed: numbers, text, lists, points
## (Vector2 with .x and .y), the built-in functions below and the functions a
## game chooses to offer. There are no objects, files, nodes or other methods to
## reach. Every call has a budget of steps, and values have a largest size, so a
## program can neither hang the game nor eat its memory.
##
## The same evaluator is used for single expressions (see expression()).

const MAX_CHARS := 8000
const MAX_STEPS := 6000        # per call from outside
const MAX_DEPTH := 12          # functions calling functions
const MAX_NESTING := 40        # brackets within brackets
const MAX_LIST := 200
const MAX_TEXT := 400

## Built-in functions and what they take: n number, v point, s text, l list, a anything;
## + = one or more of the one before; ? = the rest may be left out.
const BUILTINS := {
	"sin": "n", "cos": "n", "tan": "n", "atan2": "nn", "sqrt": "n", "pow": "nn", "exp": "n", "log": "n", "abs": "n", "sign": "n",
	"min": "nn+", "max": "nn+", "clamp": "nnn", "floor": "n", "ceil": "n", "round": "n", "fmod": "nn", "lerp": "aan", "move_toward": "nnn",
	"deg_to_rad": "n", "rad_to_deg": "n", "int": "a", "float": "a", "str": "a+", "len": "a", "range": "n?nn", "append": "la", "remove_at": "ln", "has": "aa",
	"Vector2": "nn", "length": "v", "distance": "vv", "normalized": "v", "angle": "v", "rotated": "vn", "dot": "vv",
}
const KIND_NAMES := {"n": "a number", "v": "a point", "s": "text", "l": "a list", "a": "a value"}

enum { NUM, NAME, INDEX, MEMBER, CALL, UNARY, BINARY, AND, OR, IF_ELSE, LIST }   # expressions
enum { LET, SET_ITEM, SET_MEMBER, DO, IF, FOR, WHILE, RETURN, BREAK, CONTINUE, PASS }  # statements
enum { ON, OUT, AGAIN, DONE }  # how a block ended

## Why it does not compile, or why the last call failed. "" when all is well.
var error := ""
var globals: Dictionary = {}
## name -> [Callable, signature as in BUILTINS]
var offered: Dictionary = {}
var _funcs: Dictionary = {}     # name -> {"params": [...], "body": [...]}
var _setup: Array = []          # top-level statements
var _steps := 0
var _depth := 0
var _result: Variant
# Parsing
var _tokens: Array = []         # of the expression being read: [kind, value]
var _at := 0
var _lines: Array = []          # {"n", "indent", "text"}
var _line := 0
var _nesting := 0


## Read a program. Look at `error` before using it.
static func compile(source: String, p_offered: Dictionary = {}) -> WaiSandboxCode:
	var c := WaiSandboxCode.new()
	c.offered = p_offered
	if source.length() > MAX_CHARS:
		c.error = "longer than %d characters" % MAX_CHARS
		return c
	c._split(source)
	if c.error == "":
		c._program()
	if c.error == "":
		c._check_names()
	return c


## A single expression. `inputs` are the names it may read.
static func expression(source: String, inputs: PackedStringArray, p_offered: Dictionary = {}) -> WaiSandboxCode:
	var c := WaiSandboxCode.new()
	c.offered = p_offered
	c._lines = [{"n": 1, "indent": 0, "text": source}]
	c._line = 1
	var e: Variant = c._expression(source)
	if c.error == "":
		c._funcs["_"] = {"params": Array(inputs), "body": [[RETURN, 1, e]]}
		c._check_names()
	c.error = c.error.trim_prefix("line 1: ")
	return c


## Set the top-level variables. Call once before the first call().
func start() -> bool:
	error = ""
	globals.clear()
	_steps = 0
	_depth = 0
	_block(_setup, globals)
	return error == ""


func has_func(name: String) -> bool:
	return _funcs.has(name)


func func_names() -> Array:
	return _funcs.keys()


func params_of(name: String) -> int:
	return (_funcs[name]["params"] as Array).size()


## Run one of its functions. On failure returns null and sets `error`.
func run(name: String, args: Array = []) -> Variant:
	error = ""
	_steps = 0
	_depth = 0
	return _call_own(name, args)


# --- reading -----------------------------------------------------------------------

func _fail(why: String) -> Variant:
	if error == "":
		error = "line %d: %s" % [_line, why]
	return null


## Lines without comments; a line goes on while a bracket is open.
func _split(source: String) -> void:
	var n := 0
	var open := 0
	for raw: String in source.replace("\r", "").replace("    ", "\t").split("\n"):
		n += 1
		_line = n
		var quote := ""
		var text := ""
		for ch in raw:
			if quote != "":
				if ch == quote:
					quote = ""
			elif ch in ["'", "\""]:
				quote = ch
			elif ch == "#":
				break
			elif ch in "([":
				open += 1
			elif ch in ")]":
				open -= 1
			text += ch
		if quote != "":
			_fail("text without an end")
			return
		if not _lines.is_empty() and _lines[-1].get("open", false):
			_lines[-1]["text"] += " " + text.strip_edges()
			_lines[-1]["open"] = open > 0
		elif text.strip_edges() != "":
			var body := text.lstrip("\t ")
			_lines.append({"n": n, "indent": text.length() - body.length(), "text": body.strip_edges(), "open": open > 0})


func _program() -> void:
	var i := 0
	while i < _lines.size() and error == "":
		var l: Dictionary = _lines[i]
		_line = l["n"]
		if l["indent"] > 0:
			_fail("unexpected indent")
		elif (l["text"] as String).begins_with("func "):
			var m := RegEx.create_from_string("^func\\s+([A-Za-z_]\\w*)\\s*\\(([^)]*)\\)\\s*(?:->\\s*\\w+\\s*)?:(.*)$").search(l["text"])
			if m == null:
				_fail("write a function as: func name(a, b):")
				return
			var params: Array = []
			for p: String in m.get_string(2).split(",", false):
				params.append(p.get_slice(":", 0).get_slice("=", 0).strip_edges())
			var name := m.get_string(1)
			if BUILTINS.has(name) or offered.has(name):
				_fail("%s is the name of a function that exists already" % name)
				return
			var got := _body(i, m.get_string(3))
			_funcs[name] = {"params": params, "body": got[0]}
			i = got[1]
		else:
			var got := _statement(i)
			_setup.append(got[0])
			i = got[1]


## The block that belongs to line i: what follows the colon, or the indented lines below.
## Returns [statements, next line].
func _body(i: int, rest: String) -> Array:
	var base: int = _lines[i]["indent"]
	if rest.strip_edges() != "":
		_lines[i] = {"n": _lines[i]["n"], "indent": base, "text": rest.strip_edges()}
		var one := _statement(i)
		return [[one[0]], one[1]]
	var out: Array = []
	var j := i + 1
	if j >= _lines.size() or _lines[j]["indent"] <= base:
		_fail("an indented block should follow")
		return [out, j]
	var inner: int = _lines[j]["indent"]
	while j < _lines.size() and error == "" and _lines[j]["indent"] > base:
		if _lines[j]["indent"] != inner:
			_line = _lines[j]["n"]
			_fail("uneven indent")
			break
		var got := _statement(j)
		out.append(got[0])
		j = got[1]
	return [out, j]


## One statement starting at line i. Returns [statement, next line].
func _statement(i: int) -> Array:
	_nesting += 1
	if _nesting > MAX_NESTING:
		_fail("too deeply nested")
		_nesting -= 1
		return [[PASS, 0], _lines.size()]
	var got := _statement_at(i)
	_nesting -= 1
	return got


func _statement_at(i: int) -> Array:
	var text: String = _lines[i]["text"]
	var n: int = _lines[i]["n"]
	_line = n
	var word := text.get_slice(" ", 0).get_slice(":", 0).get_slice("(", 0)
	match word:
		"if", "while":
			var parts := _head(text.substr(word.length()))
			var cond: Variant = _expression(parts[0])
			var body := _body(i, parts[1])
			if word == "while":
				return [[WHILE, n, cond, body[0]], body[1]]
			var branches: Array = [[cond, body[0]]]
			var other: Array = []
			var j: int = body[1]
			while j < _lines.size() and error == "" and _lines[j]["indent"] == _lines[i]["indent"]:
				var next: String = _lines[j]["text"]
				_line = _lines[j]["n"]
				if next.begins_with("elif ") or next.begins_with("elif("):
					parts = _head(next.substr(4))
					cond = _expression(parts[0])
					body = _body(j, parts[1])
					branches.append([cond, body[0]])
					j = body[1]
				elif next.begins_with("else") and next.substr(4).strip_edges().begins_with(":"):
					body = _body(j, next.substr(4).strip_edges().substr(1))
					other = body[0]
					j = body[1]
					break
				else:
					break
			return [[IF, n, branches, other], j]
		"for":
			var m := RegEx.create_from_string("^for\\s+([A-Za-z_]\\w*)\\s*(?::\\s*\\w+\\s*)?\\s+in\\s+(.*)$").search(text)
			if m == null:
				_fail("write a loop as: for x in list:")
				return [[PASS, n], i + 1]
			var parts := _head(m.get_string(2))
			var over: Variant = _expression(parts[0])
			var body := _body(i, parts[1])
			return [[FOR, n, m.get_string(1), over, body[0]], body[1]]
		"return":
			var rest := text.substr(6).strip_edges()
			return [[RETURN, n, _expression(rest) if rest != "" else [NUM, null]], i + 1]
		"break":
			return [[BREAK, n], i + 1]
		"continue":
			return [[CONTINUE, n], i + 1]
		"pass":
			return [[PASS, n], i + 1]
		"elif", "else", "func", "class", "extends", "match", "signal", "await", "static", "import", "def":
			_fail("%s cannot stand here" % word)
			return [[PASS, n], i + 1]
	var var_match := RegEx.create_from_string("^(?:var|const)\\s+([A-Za-z_]\\w*)\\s*(?::\\s*[A-Za-z0-9_]+\\s*)?(?::?=\\s*(.*))?$").search(text)
	if var_match:
		var value := var_match.get_string(2)
		return [[LET, n, var_match.get_string(1), _expression(value) if value != "" else [NUM, 0], true], i + 1]
	var split := _assignment(text)
	if split.is_empty():
		return [[DO, n, _expression(text)], i + 1]
	var target: Variant = _expression(split[0])
	var value: Variant = _expression(split[2])
	if error != "":
		return [[PASS, n], i + 1]
	if split[1] != "=":
		value = [BINARY, (split[1] as String).left(1), target, value]
	match target[0]:
		NAME: return [[LET, n, target[1], value, false], i + 1]
		INDEX: return [[SET_ITEM, n, target[1], target[2], value], i + 1]
		MEMBER:
			if target[1][0] == NAME:
				return [[SET_MEMBER, n, target[1][1], target[2], value], i + 1]
	_fail("cannot assign to that")
	return [[PASS, n], i + 1]


## Splits "condition: rest" at the first colon outside text and brackets.
func _head(text: String) -> Array:
	var at := _find(text, func(k: int) -> bool: return text[k] == ":")
	if at < 0:
		_fail("a colon is missing")
		return ["0", "pass"]
	return [text.left(at), text.substr(at + 1)]


## ["x", "+=", "1"] or [].
func _assignment(text: String) -> Array:
	var at := _find(text, func(k: int) -> bool:
		return text[k] == "=" and text.substr(k + 1, 1) != "=" and (k == 0 or not text[k - 1] in "=!<>"))
	if at < 1:
		return []
	var op := text[at - 1] if text[at - 1] in "+-*/" else ""
	return [text.left(at - op.length()), op + "=", text.substr(at + 1)]


static func _find(text: String, is_it: Callable) -> int:
	var quote := ""
	var open := 0
	for k in text.length():
		var ch := text[k]
		if quote != "":
			if ch == quote:
				quote = ""
		elif ch in ["'", "\""]:
			quote = ch
		elif ch in "([":
			open += 1
		elif ch in ")]":
			open -= 1
		elif open == 0 and is_it.call(k):
			return k
	return -1


# Expressions: tokens, then precedence climbing.

const LEVELS := [["or", "||"], ["and", "&&"], ["==", "!=", "<", ">", "<=", ">=", "in"], ["+", "-"], ["*", "/", "%"]]

func _expression(source: String) -> Variant:
	if error != "":
		return [NUM, 0]
	var keep := [_tokens, _at]
	_tokens = _read_tokens(source)
	_at = 0
	var e: Variant = [NUM, 0]
	if error == "":
		e = _ternary()
		if error == "" and _at < _tokens.size():
			_fail("did not expect '%s'" % _tokens[_at][1])
	_tokens = keep[0]
	_at = keep[1]
	return e


func _read_tokens(source: String) -> Array:
	var out: Array = []
	var re := RegEx.create_from_string("\\s*(?:((?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][+-]?\\d+)?)|([A-Za-z_]\\w*)|\"([^\"]*)\"|'([^']*)'|(==|!=|<=|>=|&&|\\|\\||[-+*/%<>!().,\\[\\]]))")
	var from := 0
	var text := source.strip_edges()
	while from < text.length():
		var m := re.search(text, from)
		if m == null or m.get_start() != from:
			_fail("cannot read '%s'" % text.substr(from).strip_edges().left(12))
			return []
		from = m.get_end()
		if m.get_string(1) != "":
			var digits := m.get_string(1)
			out.append(["value", digits.to_int() if digits.is_valid_int() and digits.length() < 12 else digits.to_float()])
		elif m.get_string(2) != "":
			out.append(["op" if m.get_string(2) in ["and", "or", "not", "in", "if", "else"] else "name", m.get_string(2)])
		elif m.get_string(5) != "":
			out.append(["op", m.get_string(5)])
		else:
			out.append(["value", (m.get_string(3) + m.get_string(4)).left(MAX_TEXT)])
	if out.is_empty():
		_fail("something is missing")
	return out


func _peek(op: String) -> bool:
	return _at < _tokens.size() and _tokens[_at][0] == "op" and _tokens[_at][1] == op


func _take(op: String) -> bool:
	if _peek(op):
		_at += 1
		return true
	return false


func _ternary() -> Variant:
	_nesting += 1
	if _nesting > MAX_NESTING:
		_nesting -= 1
		return _fail("too deeply nested")
	var e: Variant = _binary(0)
	if error == "" and _take("if"):
		var cond: Variant = _binary(0)
		if not _take("else"):
			_nesting -= 1
			return _fail("write: a if condition else b")
		e = [IF_ELSE, cond, e, _ternary()]
	_nesting -= 1
	return e


func _binary(level: int) -> Variant:
	if level == LEVELS.size():
		return _unary()
	if level == 2 and _take("not"):
		return [UNARY, "not", _binary(2)]
	var left: Variant = _binary(level + 1)
	while error == "" and _at < _tokens.size() and _tokens[_at][0] == "op":
		var op: String = _tokens[_at][1]
		if level == 2 and op == "not" and _at + 1 < _tokens.size() and _tokens[_at + 1][1] is String and _tokens[_at + 1][1] == "in":
			_at += 2
			left = [UNARY, "not", [BINARY, "in", left, _binary(level + 1)]]
			continue
		if not op in LEVELS[level]:
			break
		_at += 1
		var right: Variant = _binary(level + 1)
		left = [[OR, AND][level], left, right] if level < 2 else [BINARY, op, left, right]
	return left


func _unary() -> Variant:
	_nesting += 1
	var e: Variant
	if _nesting > MAX_NESTING * 2:
		e = _fail("too deeply nested")
	elif _take("-"):
		e = [UNARY, "-", _unary()]
	elif _take("+"):
		e = _unary()
	elif _take("!") or _take("not"):
		e = [UNARY, "not", _unary()]
	else:
		e = _primary()
	_nesting -= 1
	return e


func _primary() -> Variant:
	if _at >= _tokens.size():
		return _fail("the line ends too early")
	var t: Array = _tokens[_at]
	_at += 1
	var e: Variant
	if t[0] == "value":
		e = [NUM, t[1]]
	elif t[0] == "name":
		match t[1]:
			"true": e = [NUM, true]
			"false": e = [NUM, false]
			"null": e = [NUM, null]
			"PI": e = [NUM, PI]
			"TAU": e = [NUM, TAU]
			_:
				e = [CALL, t[1], _list(")")] if _take("(") else [NAME, t[1]]
	elif t[1] == "(":
		e = _ternary()
		if not _take(")"):
			return _fail("a ) is missing")
	elif t[1] == "[":
		e = [LIST, _list("]")]
	else:
		return _fail("did not expect '%s'" % t[1])
	while error == "":
		if _take("["):
			var index: Variant = _ternary()
			if not _take("]"):
				return _fail("a ] is missing")
			e = [INDEX, e, index]
		elif _take("."):
			var member: String = str(_tokens[_at][1]) if _at < _tokens.size() else ""
			_at += 1
			if not member in ["x", "y"] or _peek("("):
				return _fail(".%s does not exist; only .x and .y of a point do" % member)
			e = [MEMBER, e, member]
		else:
			break
	return e


func _list(end: String) -> Array:
	var out: Array = []
	while error == "" and not _take(end):
		out.append(_ternary())
		if not _take(",") and not _peek(end):
			_fail("a %s is missing" % end)
	return out


## Every name must be known before anything runs.
func _check_names() -> void:
	var known := {}
	_collect(_setup, known)
	_check_block(_setup, known)
	for f: String in _funcs:
		var mine := known.duplicate()
		for p: String in _funcs[f]["params"]:
			mine[p] = true
		_collect(_funcs[f]["body"], mine)
		_check_block(_funcs[f]["body"], mine)


func _collect(block: Array, into: Dictionary) -> void:
	for s: Array in block:
		match s[0]:
			LET: into[s[2]] = true
			FOR:
				into[s[2]] = true
				_collect(s[4], into)
			WHILE: _collect(s[3], into)
			IF:
				for b: Array in s[2]:
					_collect(b[1], into)
				_collect(s[3], into)


func _check_block(block: Array, known: Dictionary) -> void:
	for s: Array in block:
		_line = s[1]
		match s[0]:
			LET: _check(s[3], known)
			SET_ITEM:
				for e: Variant in [s[2], s[3], s[4]]:
					_check(e, known)
			SET_MEMBER:
				_check([NAME, s[2]], known)
				_check(s[4], known)
			DO, RETURN: _check(s[2], known)
			FOR:
				_check(s[3], known)
				_check_block(s[4], known)
			WHILE:
				_check(s[2], known)
				_check_block(s[3], known)
			IF:
				for b: Array in s[2]:
					_check(b[0], known)
					_check_block(b[1], known)
				_check_block(s[3], known)


func _check(e: Variant, known: Dictionary) -> void:
	if error != "":
		return
	match e[0]:
		NAME:
			if not known.has(e[1]):
				_fail("%s is not a known variable" % e[1])
		CALL:
			var n: int = e[2].size()
			if _funcs.has(e[1]):
				if n != params_of(e[1]):
					_fail("%s takes %d argument(s)" % [e[1], params_of(e[1])])
			elif BUILTINS.has(e[1]) or offered.has(e[1]):
				var takes: String = BUILTINS[e[1]] if BUILTINS.has(e[1]) else offered[e[1]][1]
				if n < _least(takes) or n > _most(takes):
					_fail("%s takes %s argument(s)" % [e[1], _least(takes) if _least(takes) == _most(takes) else "%d or more" % _least(takes)])
			else:
				_fail("%s() is not an allowed function" % e[1])
			for a: Variant in e[2]:
				_check(a, known)
		LIST:
			for a: Variant in e[1]:
				_check(a, known)
		INDEX, AND, OR:
			_check(e[1], known)
			_check(e[2], known)
		MEMBER: _check(e[1], known)
		UNARY: _check(e[2], known)
		BINARY:
			_check(e[2], known)
			_check(e[3], known)
		IF_ELSE:
			for k in [1, 2, 3]:
				_check(e[k], known)


static func _least(takes: String) -> int:
	return takes.get_slice("?", 0).replace("+", "").length()


static func _most(takes: String) -> int:
	return 20 if takes.ends_with("+") else takes.replace("?", "").length()


# --- running -----------------------------------------------------------------------

func _spend() -> bool:
	_steps += 1
	if _steps > MAX_STEPS:
		_fail("too much work for one call")
	return error == ""


func _call_own(name: String, args: Array) -> Variant:
	var f: Dictionary = _funcs[name]
	if _depth >= MAX_DEPTH:
		return _fail("functions call each other too deeply")
	_depth += 1
	var local := {}
	for i in (f["params"] as Array).size():
		local[f["params"][i]] = args[i] if i < args.size() else null
	_result = null
	var came_back := _block(f["body"], local)
	_depth -= 1
	var out: Variant = _result if came_back == DONE else null
	_result = null
	return out if error == "" else null


func _block(block: Array, local: Dictionary) -> int:
	for s: Array in block:
		_line = s[1]
		if not _spend():
			return OUT
		match s[0]:
			LET:
				var v: Variant = _eval(s[3], local)
				_line = s[1]
				if not _fits(v):
					return OUT
				if s[4] or local.has(s[2]) or not globals.has(s[2]):
					local[s[2]] = v
				else:
					globals[s[2]] = v
			SET_ITEM:
				var list: Variant = _eval(s[2], local)
				var i: Variant = _eval(s[3], local)
				var v: Variant = _eval(s[4], local)
				_line = s[1]
				if error == "" and (typeof(list) != TYPE_ARRAY or not _num(i) or int(i) < -list.size() or int(i) >= list.size()):
					_fail("no such place in the list")
				elif error == "" and typeof(v) == TYPE_ARRAY:
					_fail("a list inside a list can only be written out whole")
				if error != "":
					return OUT
				list[int(i)] = v
			SET_MEMBER:
				var v: Variant = _eval(s[4], local)
				var where := local if local.has(s[2]) else globals
				_line = s[1]
				if error == "" and (typeof(where.get(s[2])) != TYPE_VECTOR2 or not _num(v)):
					_fail("%s is not a point" % s[2])
				if error != "":
					return OUT
				var p: Vector2 = where[s[2]]
				where[s[2]] = Vector2(v, p.y) if s[3] == "x" else Vector2(p.x, v)
			DO:
				_eval(s[2], local)
			IF:
				var chosen: Array = s[3]
				for b: Array in s[2]:
					if _truth(_eval(b[0], local)):
						chosen = b[1]
						break
				if error == "":
					var how := _block(chosen, local)
					if how != ON:
						return how
			FOR:
				var over: Variant = _eval(s[3], local)
				if _num(over):
					over = range(clampi(int(over), 0, MAX_LIST))
				if error == "" and typeof(over) != TYPE_ARRAY:
					_line = s[1]
					_fail("one can only go through a list or a number")
				if error != "":
					return OUT
				for v: Variant in (over as Array).duplicate():
					local[s[2]] = v
					var how := _block(s[4], local)
					if how == DONE or error != "":
						return how
					if how == OUT:
						break
			WHILE:
				while _spend() and _truth(_eval(s[2], local)):
					var how := _block(s[3], local)
					if how == DONE or error != "":
						return how
					if how == OUT:
						break
			RETURN:
				var v: Variant = _eval(s[2], local)
				_line = s[1]
				if not _fits(v):
					return OUT
				_result = v
				return DONE
			BREAK: return OUT
			CONTINUE: return AGAIN
		if error != "":
			return OUT
	return ON


## Small enough to keep, and a real number. Says why not.
func _fits(v: Variant, deep: int = 0) -> bool:
	if error != "":
		return false
	match typeof(v):
		TYPE_STRING:
			if (v as String).length() > MAX_TEXT:
				_fail("text longer than %d characters" % MAX_TEXT)
		TYPE_FLOAT:
			if not is_finite(v):
				_fail("not a finite number")
		TYPE_VECTOR2:
			if not (v as Vector2).is_finite():
				_fail("not a finite point")
		TYPE_ARRAY:
			if (v as Array).size() > MAX_LIST or deep > 1:
				_fail("the list is too large")
			else:
				for item: Variant in v:
					if not _fits(item, deep + 1):
						return false
	return error == ""


static func _num(v: Variant) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT]


static func _truth(v: Variant) -> bool:
	match typeof(v):
		TYPE_NIL: return false
		TYPE_STRING: return v != ""
		TYPE_ARRAY: return not (v as Array).is_empty()
		TYPE_VECTOR2: return v != Vector2.ZERO
	return bool(v)


func _eval(e: Variant, local: Dictionary) -> Variant:
	if error != "":
		return null
	match e[0]:
		NUM: return e[1]
		NAME:
			if local.has(e[1]):
				return local[e[1]]
			if globals.has(e[1]):
				return globals[e[1]]
			return _fail("%s has no value yet" % e[1])
		LIST:
			var out: Array = []
			for item: Variant in e[1]:
				out.append(_eval(item, local))
			return out if _fits(out) else null
		INDEX:
			var from: Variant = _eval(e[1], local)
			var i: Variant = _eval(e[2], local)
			if error != "":
				return null
			if not typeof(from) in [TYPE_ARRAY, TYPE_STRING] or not _num(i):
				return _fail("only a list has places, and they are numbers")
			var size: int = from.size() if typeof(from) == TYPE_ARRAY else (from as String).length()
			if int(i) < -size or int(i) >= size:
				return _fail("no such place in the list")
			return from[int(i)]
		MEMBER:
			var p: Variant = _eval(e[1], local)
			if typeof(p) != TYPE_VECTOR2:
				return _fail("only a point has .%s" % e[2])
			return p.x if e[2] == "x" else p.y
		AND: return _truth(_eval(e[1], local)) and _truth(_eval(e[2], local))
		OR: return _truth(_eval(e[1], local)) or _truth(_eval(e[2], local))
		IF_ELSE: return _eval(e[2], local) if _truth(_eval(e[1], local)) else _eval(e[3], local)
		UNARY:
			var v: Variant = _eval(e[2], local)
			if e[1] == "not":
				return not _truth(v)
			if not typeof(v) in [TYPE_INT, TYPE_FLOAT, TYPE_VECTOR2]:
				return _fail("- needs a number")
			return -v
		BINARY: return _binary_op(e[1], _eval(e[2], local), _eval(e[3], local))
		CALL:
			var args: Array = []
			for a: Variant in e[2]:
				args.append(_eval(a, local))
				if not _fits(args[-1]):
					return null
			if error != "" or not _spend():
				return null
			if _funcs.has(e[1]):
				var line := _line
				var got: Variant = _call_own(e[1], args)
				if error == "":
					_line = line
				return got
			var takes: String = BUILTINS[e[1]] if BUILTINS.has(e[1]) else offered[e[1]][1]
			var why := _mismatch(takes, args)
			if why != "":
				return _fail("%s: %s" % [e[1], why])
			var out: Variant = _builtin(e[1], args) if BUILTINS.has(e[1]) else (offered[e[1]][0] as Callable).callv(args)
			return out if _fits(out) else null
	return null


static func _mismatch(takes: String, args: Array) -> String:
	var kinds := takes.replace("?", "").replace("+", "")
	for i in args.size():
		var kind := kinds[mini(i, kinds.length() - 1)]
		var ok := true
		match kind:
			"n": ok = _num(args[i]) or typeof(args[i]) == TYPE_BOOL
			"v": ok = typeof(args[i]) == TYPE_VECTOR2
			"s": ok = typeof(args[i]) == TYPE_STRING
			"l": ok = typeof(args[i]) == TYPE_ARRAY
		if not ok:
			return "argument %d must be %s" % [i + 1, KIND_NAMES[kind]]
	return ""


func _binary_op(op: String, a: Variant, b: Variant) -> Variant:
	if error != "":
		return null
	var ta := TYPE_INT if typeof(a) == TYPE_BOOL and op not in ["==", "!="] else typeof(a)
	var tb := TYPE_INT if typeof(b) == TYPE_BOOL and op not in ["==", "!="] else typeof(b)
	if ta != typeof(a):
		a = int(a)
	if tb != typeof(b):
		b = int(b)
	var numbers := _num(a) and _num(b)
	match op:
		"==": return a == b if numbers or ta == tb else false
		"!=": return a != b if numbers or ta == tb else true
		"in":
			return _has(b, a)
	if numbers:
		match op:
			"+": return a + b
			"-": return a - b
			"*": return a * b
			"/", "%":
				if b == 0:
					return _fail("division by zero")
				if op == "/":
					return a / b
				return fmod(a, b) if ta == TYPE_FLOAT or tb == TYPE_FLOAT else a % b
			"<": return a < b
			">": return a > b
			"<=": return a <= b
			">=": return a >= b
	if ta == TYPE_VECTOR2 and tb == TYPE_VECTOR2 and op in ["+", "-"]:
		return a + b if op == "+" else a - b
	if ta == TYPE_VECTOR2 and _num(b) and op in ["*", "/"] and (op == "*" or b != 0):
		return a * b if op == "*" else a / b
	if tb == TYPE_VECTOR2 and _num(a) and op == "*":
		return b * a
	if op == "+" and ta == TYPE_STRING and tb == TYPE_STRING:
		return (a + b) if (a as String).length() + (b as String).length() <= MAX_TEXT else _fail("the text gets too long")
	if op == "+" and ta == TYPE_ARRAY and tb == TYPE_ARRAY:
		return (a + b) if (a as Array).size() + (b as Array).size() <= MAX_LIST else _fail("the list gets too long")
	return _fail("cannot do %s %s %s%s" % [type_string(ta), op, type_string(tb), "; use str() to join text" if op == "+" else ""])


static func _has(where: Variant, what: Variant) -> bool:
	if typeof(where) == TYPE_ARRAY:
		return (where as Array).has(what)
	if typeof(where) == TYPE_STRING and typeof(what) == TYPE_STRING:
		return (what as String) in (where as String)
	return false


func _builtin(name: String, a: Array) -> Variant:
	match name:
		"sin": return sin(a[0])
		"cos": return cos(a[0])
		"tan": return tan(a[0])
		"atan2": return atan2(a[0], a[1])
		"sqrt": return sqrt(maxf(0.0, a[0]))
		"pow": return pow(a[0], a[1])
		"exp": return exp(a[0])
		"log": return log(maxf(1e-12, a[0]))
		"abs": return abs(a[0])
		"sign": return signf(a[0])
		"min": return a.min()
		"max": return a.max()
		"clamp": return clampf(a[0], a[1], a[2])
		"floor": return floori(a[0])
		"ceil": return ceili(a[0])
		"round": return roundi(a[0])
		"fmod": return fmod(a[0], a[1]) if float(a[1]) != 0.0 else _fail("division by zero")
		"lerp":
			if _num(a[0]) and _num(a[1]):
				return lerpf(a[0], a[1], a[2])
			if typeof(a[0]) == TYPE_VECTOR2 and typeof(a[1]) == TYPE_VECTOR2:
				return (a[0] as Vector2).lerp(a[1], a[2])
			return _fail("lerp needs two numbers or two points")
		"move_toward": return move_toward(a[0], a[1], a[2])
		"deg_to_rad": return deg_to_rad(a[0])
		"rad_to_deg": return rad_to_deg(a[0])
		"int": return int(a[0]) if _num(a[0]) or typeof(a[0]) in [TYPE_STRING, TYPE_BOOL] else 0
		"float": return float(a[0]) if _num(a[0]) or typeof(a[0]) in [TYPE_STRING, TYPE_BOOL] else 0.0
		"str":
			var text := ""
			for part: Variant in a:
				text += str(snappedf(part, 0.01) if typeof(part) == TYPE_FLOAT else part)
			return text
		"len": return a[0].size() if typeof(a[0]) == TYPE_ARRAY else (a[0] as String).length() if typeof(a[0]) == TYPE_STRING else 0
		"range":
			var out: Array = []
			var from := int(a[0]) if a.size() > 1 else 0
			var to := int(a[1]) if a.size() > 1 else int(a[0])
			var step := int(a[2]) if a.size() > 2 else 1
			while step != 0 and out.size() < MAX_LIST and (from < to if step > 0 else from > to):
				out.append(from)
				from += step
			return out
		"append":
			if typeof(a[1]) == TYPE_ARRAY or (a[0] as Array).size() >= MAX_LIST:
				return _fail("cannot append that")
			(a[0] as Array).append(a[1])
			return a[0]
		"remove_at":
			if int(a[1]) >= 0 and int(a[1]) < (a[0] as Array).size():
				(a[0] as Array).remove_at(int(a[1]))
			return a[0]
		"has": return _has(a[0], a[1])
		"Vector2": return Vector2(a[0], a[1])
		"length": return (a[0] as Vector2).length()
		"distance": return (a[0] as Vector2).distance_to(a[1])
		"normalized": return (a[0] as Vector2).normalized()
		"angle": return (a[0] as Vector2).angle()
		"rotated": return (a[0] as Vector2).rotated(a[1])
		"dot": return (a[0] as Vector2).dot(a[1])
	return null
