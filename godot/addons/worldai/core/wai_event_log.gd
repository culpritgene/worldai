class_name WaiEventLog
extends RefCounted
## Append-only event log. Assigns seq, keeps events in memory and, when a path is
## open, writes one JSON object per line (JSONL).
## TODO: move file writes to a worker thread once logs get large (golf tracks).

signal committed(event: WaiEvent)

## Bookkeeping events dropped from the file when detail is "acted": requests
## that nobody acted on. They never change state, so replay is unaffected.
const UNACTED_TYPES := ["decision.requested", "decision.timed_out"]

var events: Array[WaiEvent] = []
var detail: String = "full"
var path: String = ""
var _file: FileAccess
var _start_ms: int = Time.get_ticks_msec()


func open(p_path: String) -> Error:
	var dir := p_path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		var err := DirAccess.make_dir_recursive_absolute(dir)
		if err != OK:
			return err
	_file = FileAccess.open(p_path, FileAccess.WRITE)
	if _file == null:
		return FileAccess.get_open_error()
	path = p_path
	return OK


func append(event: WaiEvent, tick: int) -> WaiEvent:
	assert(event.seq == -1, "event already committed")
	event.seq = events.size()
	event.tick = tick
	event.wall_ms = Time.get_ticks_msec() - _start_ms
	events.append(event)
	if _file and not (detail == "acted" and event.type in UNACTED_TYPES):
		_file.store_line(JSON.stringify(event.to_dict()))
	committed.emit(event)
	return event


func close() -> void:
	if _file:
		_file.flush()
		_file = null


static func load_jsonl(p_path: String) -> Array[WaiEvent]:
	var out: Array[WaiEvent] = []
	var f := FileAccess.open(p_path, FileAccess.READ)
	if f == null:
		push_error("cannot open log %s" % p_path)
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "":
			continue
		var d: Variant = JSON.parse_string(line)
		if typeof(d) != TYPE_DICTIONARY:
			push_error("bad log line: %s" % line)
			continue
		out.append(WaiEvent.from_dict(d))
	return out
