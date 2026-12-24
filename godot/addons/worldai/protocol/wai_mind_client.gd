class_name WaiMindClient
extends Node
## WebSocket client for the mind service (Actor Protocol v1, see
## protocol/actor_protocol.schema.json). Add it to the tree: it polls in _process.

signal connected
signal disconnected

const VERSION := 1

var url: String = "ws://127.0.0.1:8765"
var token: String = ""
var match_id: String = ""
var is_ready: bool = false
var _ws := WebSocketPeer.new()
var _pending: Dictionary = {}  # decision_id -> WaiDecisionRequest
var _outbox: Array[String] = []
var _was_open := false
## Heartbeat: a ping every heartbeat_ms; unreachable after miss_limit missed pongs.
var heartbeat_ms: int = 1000
var miss_limit: int = 3
var _last_ping_ms := 0
var _last_pong_ms := -1


func connect_to_service(p_url: String, p_token: String, p_match_id: String) -> Error:
	url = p_url
	token = p_token
	match_id = p_match_id
	return _ws.connect_to_url(url)


func request_decision(request: WaiDecisionRequest, mind: String) -> void:
	_pending[request.decision_id] = request
	_send(request.to_protocol(mind))


func send_perceive(actor_id: String, event: WaiEvent) -> void:
	_send({"type": "perceive", "actor_id": actor_id, "events": [event.to_dict()]})


func cancel(decision_id: String) -> void:
	_pending.erase(decision_id)
	_send({"type": "cancel", "decision_id": decision_id})


func is_reachable() -> bool:
	if not is_ready:
		return false
	return Time.get_ticks_msec() - _last_pong_ms <= heartbeat_ms * miss_limit


func _send(msg: Dictionary) -> void:
	var text := JSON.stringify(msg)
	if is_ready:
		_ws.send_text(text)
	else:
		_outbox.append(text)


func _process(_delta: float) -> void:
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		if not _was_open:
			_was_open = true
			_ws.send_text(JSON.stringify({"type": "hello", "version": VERSION, "token": token, "match_id": match_id}))
		var now := Time.get_ticks_msec()
		if is_ready and now - _last_ping_ms >= heartbeat_ms:
			_last_ping_ms = now
			_ws.send_text(JSON.stringify({"type": "ping", "t": now}))
		while _ws.get_available_packet_count() > 0:
			_handle(_ws.get_packet().get_string_from_utf8())
	elif st == WebSocketPeer.STATE_CLOSED and _was_open:
		_was_open = false
		is_ready = false
		disconnected.emit()


func _handle(text: String) -> void:
	var msg: Variant = JSON.parse_string(text)
	if typeof(msg) != TYPE_DICTIONARY:
		push_warning("mind: bad message %s" % text)
		return
	match msg.get("type", ""):
		"hello_ok":
			is_ready = true
			_last_pong_ms = Time.get_ticks_msec()
			for t in _outbox:
				_ws.send_text(t)
			_outbox.clear()
			connected.emit()
		"pong":
			_last_pong_ms = Time.get_ticks_msec()
		"intent":
			var req: WaiDecisionRequest = _pending.get(msg.get("decision_id", ""))
			if req:
				_pending.erase(req.decision_id)
				req.fulfill(WaiIntent.from_dict(msg.get("intent", {})))
		"error":
			push_warning("mind error: %s" % msg.get("message", ""))
			var failed: WaiDecisionRequest = _pending.get(msg.get("decision_id", ""))
			if failed:  # no answer is coming: let the runner fall back now instead of waiting out the deadline
				_pending.erase(failed.decision_id)
				failed.close()
		_:
			push_warning("mind: unknown message type %s" % msg.get("type", ""))
