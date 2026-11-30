extends SceneTree

const Service = preload("res://scripts/progress_service.gd")
const Checkpoint = preload("res://scripts/progress_checkpoint.gd")
const USER := "c0000000-0000-4000-8000-000000000001"
const OTHER := "c0000000-0000-4000-8000-000000000002"

class MockService extends Service:
	var replies: Array[Dictionary] = []
	var requests: Array[Dictionary] = []
	var delay := false

	func _http(method: int, query: String, payload: Dictionary, _headers: PackedStringArray) -> Dictionary:
		requests.append({"method": method, "query": query, "payload": payload})
		if replies.is_empty():
			push_error("Unexpected mock HTTP request")
			return {"status": 400, "data": null}
		var reply: Dictionary = replies.pop_front()
		if delay:
			await get_tree().process_frame
		return reply

var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func initial() -> Dictionary:
	return {"user_id": USER, "credits": 0, "current_milestone_id": "PRIMEROS_PASOS", "completed_milestones": [],
		"unlocked_blocks": [], "unlocked_astronauts": [1], "unlocked_stations": ["MESON_PATAS"], "hardware_upgrades": [],
		"sector_size": 3, "checkpoint_state": {}, "schema_version": 1, "revision": 0}


func reply(status: int, data: Variant = null) -> Dictionary:
	return {"status": status, "data": data}


func run() -> void:
	var auth := root.get_node("AuthService")
	var singleton := root.get_node("ProgressService")
	var mock := MockService.new()
	root.add_child(mock)
	await mock.load_progress()
	check(mock.state == "guest" and mock.requests.is_empty(), "invitado sin solicitudes")
	auth._accept_session({"access_token": "fake", "refresh_token": "fake", "user": {"id": USER, "email": "qa@example.test"}, "expires_in": 3600})
	mock.replies.assign([reply(0), reply(0), reply(0)])
	await mock.load_progress()
	check(mock.state == "error" and mock.requests.size() == 3 and not await mock.start_new(), "red durante carga, reintentos sin INSERT")
	mock.replies.assign([reply(200, []), reply(201, [initial()])])
	await mock.load_progress()
	check(mock.state == "new", "ausencia confirmada")
	check(await mock.start_new() and mock.row.revision == 0, "usuario nuevo")

	var packed := load("res://escenas/principal.tscn") as PackedScene
	var game := packed.instantiate()
	root.add_child(game)
	await process_frame
	game.mundo_3d.meson_patas.insumos_actuales = 1
	game._verificar_hitos_sandbox(true)
	var first := Checkpoint.capture(game)
	check(first.credits == 20 and first.completed_milestones == ["PRIMEROS_PASOS"] and first.current_milestone_id == "FRICCION_Y_REPETICION", "hito, recompensa y siguiente fase en un checkpoint")
	game._comprar_mejora_arbol({"cat": "bloque", "costo": 20, "id": "BLOQUE_BUCLE", "desbloquea_comando": "BUCLE", "fase": "BUCLE", "indice_requerido": 1})
	var purchased := Checkpoint.capture(game)
	check(purchased.credits == 0 and "BUCLE" in purchased.unlocked_blocks, "compra y saldo en el mismo checkpoint")
	game.indice_hito_actual = 3
	game.hitos_completados.assign([0, 1, 2])
	game.creditos = 250
	game.bloques_adquiridos.assign(["BUCLE"])
	game.astronautas_desbloqueados.assign([1, 2, 3])
	game.estaciones_desbloqueadas.assign(["MESON_PATAS", "MAQUINA_CINTA", "MESA_SPIDO", "BANDEJA_INTERMEDIA", "COMPUERTA_ENTREGA"])
	game.mejoras_hardware_adquiridas.assign(["MEJORA_CINTA"])
	game._aplicar_hito_actual(false)
	game.mundo_3d.meson_patas.insumos_actuales = 1
	game.mundo_3d.maquina_cinta.productos_almacenados = 2
	game.mundo_3d.mesa_spid.restaurar_montaje(["PIEZA_1", "PIEZA_2"])
	game.mundo_3d.astronauta_2.configurar_inicio(Vector2i(0, -1), 2)
	game.lienzo_a2.agregar_comando("AVANZAR", 2)
	game.lienzo.agregar_comando("BUCLE")
	var snapshot := Checkpoint.capture(game)
	game.free()
	check(Checkpoint.valid_snapshot(snapshot), "checkpoint generado por gameplay")
	var saved := snapshot.duplicate(true)
	saved.user_id = USER
	saved.revision = 1
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(saved))
	mock.replies.assign([reply(0), reply(200, [decoded])])
	check(mock.queue_checkpoint(snapshot, USER), "checkpoint en cola")
	check(await mock.flush() and mock.row.revision == 1 and mock.requests.back().query.ends_with("revision=eq.0"), "guardado con CAS y reintento")
	var patch: Dictionary = mock.requests.back().payload
	check(patch.credits is int and patch.sector_size is int and patch.schema_version is int and patch.revision is int, "PATCH conserva literales integer para PostgREST")

	# Recreate the scene from a JSON response as on a new game launch.
	singleton.row = decoded
	singleton.state = "ready"
	var restored := packed.instantiate()
	root.add_child(restored)
	await process_frame
	check(restored.creditos == 250 and restored.indice_hito_actual == 3 and restored.hitos_completados == [0, 1, 2], "saldo e hitos restaurados sin recompensas")
	check(restored.mundo_3d.astronauta_2.visible and restored.mundo_3d.astronauta_2.orientacion_actual == 2 and restored.mundo_3d.maquina_cinta.visible, "astros, posiciones y estaciones")
	var program_a: Array = restored.lienzo.obtener_secuencia_comandos()
	var program_b: Array = restored.lienzo_a2.obtener_secuencia_comandos()
	check(program_a.size() == 1 and program_b.size() == 1 and program_a[0].id_comando == "BUCLE" and program_b[0].parametro_valor == 2, "programas de dos astros")
	check(restored.mundo_3d.maquina_cinta.productos_almacenados == 2 and restored.mundo_3d.maquina_cinta.tiempo_procesamiento == 0.5 and restored.mundo_3d.meson_patas.insumos_actuales == 1, "inventario y hardware restaurados sin cobro")
	check(restored.mundo_3d.mesa_spid.etapas_completadas.size() == 2 and restored.mundo_3d.mesa_spid.spid_chasis.visible, "ensamblaje parcial restaurado")
	check(restored.mundo_3d.celdas_suministro.has(Vector2i(-1, 1)) and restored.mundo_3d.contenedor_piezas.get_child_count() == 1, "suministro y piezas sin duplicados")
	singleton._conflict = true
	await restored._salir_con_guardado(false)
	var dialogs := restored.find_children("*", "ConfirmationDialog", false, false)
	check(dialogs.size() == 1 and restored.is_inside_tree(), "regreso al menú requiere confirmación ante guardado pendiente")
	if dialogs.size() == 1:
		dialogs[0].canceled.emit()
	singleton._conflict = false
	restored.free()

	var next := snapshot.duplicate(true)
	next.credits = 251
	mock.queue_checkpoint(next, USER)
	mock.replies.assign([reply(503), reply(503), reply(503), reply(503), reply(503), reply(503)])
	check(not await mock.flush() and mock.row.revision == 1 and not mock.message.is_empty(), "guardado fallido conserva la revisión local")
	var conflict := decoded.duplicate(true)
	conflict.revision = 2
	conflict.credits = 400
	mock.replies.assign([reply(200, []), reply(200, [conflict])])
	check(not await mock.flush() and mock.message == mock.CONFLICT, "revisión ajena sin sobrescritura")
	mock.discard_pending()
	mock.replies.assign([reply(200, [decoded])])
	mock.delay = true
	mock.load_progress()
	auth._clear_session()
	auth._accept_session({"access_token": "other", "refresh_token": "other", "user": {"id": OTHER, "email": "qa2@example.test"}, "expires_in": 3600})
	await process_frame
	check(mock.user_id == OTHER and mock.row.is_empty() and mock.state == "unloaded", "respuesta obsoleta tras cambio de cuenta")
	mock.replies.assign([reply(200, [decoded])])
	await mock.load_progress()
	check(mock.state == "error" and mock.row.is_empty(), "respuesta con UUID ajeno rechazada")
	auth._clear_session()
	auth._accept_session({"access_token": "first", "refresh_token": "fake", "user": {"id": USER, "email": "qa@example.test"}, "expires_in": 3600})
	singleton.row = decoded
	singleton.state = "ready"
	var stale_game := packed.instantiate()
	root.add_child(stale_game)
	await process_frame
	check(stale_game._sesion_de_progreso_vigente(), "escena vinculada a una sesión")
	auth._clear_session()
	auth._accept_session({"access_token": "second", "refresh_token": "fake", "user": {"id": USER, "email": "qa@example.test"}, "expires_in": 3600})
	singleton.row = decoded
	singleton.state = "ready"
	stale_game.ganar_creditos(100)
	stale_game._capturar_progreso()
	check(not stale_game._sesion_de_progreso_vigente() and singleton._pending.is_empty(), "mismo UUID en otra sesión no reactiva una escena antigua")
	stale_game.free()
	auth._clear_session()
	quit(failures)
