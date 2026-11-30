extends Node

signal changed

const Contract = preload("res://scripts/progress_checkpoint.gd")
const URL := "https://ulivinilxszdyazignbi.supabase.co/rest/v1/player_progress_zero"
const CONNECTION := "No se pudo conectar con el progreso. Inténtalo de nuevo."
const CONFLICT := "Otra sesión guardó cambios. Vuelve a cargar la partida antes de continuar."

var state := "guest"
var message := ""
var row: Dictionary = {}
var user_id := ""
var _generation := 0
var _pending: Dictionary = {}
var _saving := false
var _conflict := false
var _timer: Timer
@onready var _auth: Node = get_node("/root/AuthService")


func discard_pending() -> void:
	_generation += 1
	_saving = false
	_timer.stop()
	_pending.clear()
	_conflict = false
	row = {}
	_set_state("guest" if user_id.is_empty() else "unloaded")


func session_generation() -> int:
	return _generation


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 1.5
	add_child(_timer)
	_timer.timeout.connect(flush)
	_auth.session_changed.connect(_account_changed)
	_account_changed()


func _account_changed() -> void:
	var next: String = _auth.get_current_user().get("id", "")
	if next == user_id:
		return
	_generation += 1
	user_id = next
	_timer.stop()
	_pending.clear()
	row = {}
	_saving = false
	_conflict = false
	_set_state("guest" if next.is_empty() else "unloaded")


func load_progress() -> void:
	if user_id.is_empty() or state not in ["unloaded", "error"]:
		return
	var generation := _generation
	_set_state("loading")
	var response := await _request(HTTPClient.METHOD_GET, _filter(), {}, generation)
	if generation != _generation:
		return
	if response.status == 200 and response.data is Array:
		if response.data.is_empty():
			row = {}
			_set_state("new")
			return
		var loaded := _decode(response.data)
		if not loaded.is_empty():
			row = loaded
			_set_state("ready")
			return
	_set_state("error", CONNECTION if _transient(response.status) else "No se pudo cargar una partida válida.")


func start_new() -> bool:
	if state != "new" or user_id.is_empty():
		return false
	var generation := _generation
	_set_state("loading")
	var response := await _request(HTTPClient.METHOD_POST, "", {"user_id": user_id}, generation)
	if generation != _generation:
		return false
	if response.status == 201:
		var created := _decode(response.data)
		if not created.is_empty() and created.revision == 0:
			row = created
			_set_state("ready")
			return true
	_set_state("error", CONNECTION)
	# A lost response or duplicate INSERT can mean another writer created it.
	# Always read again before attempting another creation.
	await load_progress()
	return generation == _generation and state == "ready"


func queue_checkpoint(snapshot: Dictionary, owner: String) -> bool:
	if owner.is_empty() or owner != user_id or state != "ready" or _conflict:
		return false
	if not Contract.valid_snapshot(snapshot):
		message = "El checkpoint no es válido."
		changed.emit()
		return false
	_pending = snapshot.duplicate(true) if not _matches(row, snapshot) or _saving else {}
	if not _pending.is_empty() and not _saving:
		_timer.start()
	return true


func flush() -> bool:
	_timer.stop()
	var generation := _generation
	while _saving and generation == _generation:
		await changed
	if generation != _generation or _conflict:
		return false
	while not _pending.is_empty() and state == "ready":
		var snapshot := _pending.duplicate(true)
		var expected: int = row.revision
		var payload := snapshot.duplicate(true)
		payload.revision = expected + 1
		_saving = true
		var response := await _request(HTTPClient.METHOD_PATCH, _filter() + "&revision=eq." + str(expected), payload, generation)
		if generation != _generation:
			return false
		var saved := _decode(response.data) if response.status == 200 else {}
		if saved.is_empty() and (response.status in [200, 409] or _transient(response.status)):
			var probe := await _request(HTTPClient.METHOD_GET, _filter(), {}, generation)
			if generation != _generation:
				return false
			var remote := _decode(probe.data) if probe.status == 200 else {}
			if not remote.is_empty() and remote.revision != expected:
				if remote.revision == expected + 1 and _matches(remote, snapshot):
					saved = remote
				else:
					_conflict = true
		_saving = false
		if saved.is_empty() or saved.revision != expected + 1 or not _matches(saved, snapshot):
			message = CONFLICT if _conflict else "No se pudo confirmar el guardado. Inténtalo de nuevo."
			changed.emit()
			return false
		row = saved
		if _pending == snapshot:
			_pending.clear()
		message = ""
		changed.emit()
	return _pending.is_empty()


func _matches(remote: Dictionary, snapshot: Dictionary) -> bool:
	# Compare JSON numbers without using the parsed floats as the PATCH body:
	# PostgREST requires integer literals for integer columns.
	var normalized: Dictionary = JSON.parse_string(JSON.stringify(snapshot))
	for key in normalized:
		if remote.get(key) != normalized[key]:
			return false
	return true


func _decode(data: Variant) -> Dictionary:
	if not data is Array or data.size() != 1 or not data[0] is Dictionary:
		return {}
	var candidate: Dictionary = data[0]
	if candidate.get("user_id") != user_id or not Contract.whole(candidate.get("revision"), 0, 9007199254740990):
		return {}
	if not Contract.valid_snapshot(candidate):
		return {}
	candidate.revision = int(candidate.revision)
	return candidate


func _filter() -> String:
	return "?user_id=eq." + user_id.uri_encode()


func _set_state(next: String, error := "") -> void:
	state = next
	message = error
	changed.emit()


func _transient(status: int) -> bool:
	return status in [0, 408, 429] or status >= 500


func _request(method: int, query: String, payload: Dictionary, generation: int) -> Dictionary:
	var refreshed := false
	var response := {"status": 0, "data": null}
	for attempt in range(3):
		if generation != _generation:
			break
		var headers: PackedStringArray = _auth.progress_headers(user_id)
		if headers.is_empty():
			return {"status": 401, "data": null}
		headers.append("Content-Type: application/json")
		headers.append("Prefer: return=representation")
		response = await _http(method, query, payload, headers)
		if generation != _generation:
			break
		if response.status == 401 and not refreshed:
			refreshed = true
			if await _auth.refresh_for_progress(user_id):
				continue
		if not _transient(response.status) or method == HTTPClient.METHOD_POST:
			break
		if attempt < 2:
			await get_tree().create_timer(0.4 * (attempt + 1), true, false, true).timeout
	return response


func _http(method: int, query: String, payload: Dictionary, headers: PackedStringArray) -> Dictionary:
	var request := HTTPRequest.new()
	request.timeout = 6.0
	request.max_redirects = 0
	request.body_size_limit = 1048576
	add_child(request)
	if request.request(URL + query, headers, method, "" if payload.is_empty() else JSON.stringify(payload)) != OK:
		request.queue_free()
		return {"status": 0, "data": null}
	var result: Array = await request.request_completed
	request.queue_free()
	return {"status": result[1], "data": JSON.parse_string(result[3].get_string_from_utf8())} if result[0] == HTTPRequest.RESULT_SUCCESS else {"status": 0, "data": null}
