extends RefCounted

const Milestones = preload("res://scripts/hitos_sandbox.gd")
const Piece = preload("res://escenas/pieza_taller.tscn")
const BASE_STATION := "MESON_PATAS"
const STATIONS := ["MESON_PATAS", "MESON_SENSORES", "MAQUINA_CINTA", "BANDEJA_INTERMEDIA", "MESA_SPIDO", "COMPUERTA_ENTREGA"]
const STATION_FIELDS := {
	"MESON_PATAS": {"input_count": "insumos_actuales", "output_count": "productos_almacenados"},
	"MESON_SENSORES": {"input_count": "insumos_actuales", "output_count": "productos_almacenados"},
	"MAQUINA_CINTA": {"output_count": "productos_almacenados"},
	"BANDEJA_INTERMEDIA": {"stock": "stock_actual", "stored_type": "tipo_almacenado"},
	"MESA_SPIDO": {"completed_stages": "etapas_completadas", "diagnostic_run": "diagnostico_ejecutado"},
	"COMPUERTA_ENTREGA": {"robots_dispatched": "robots_despachados_total"},
}


static func whole(value: Variant, low: int, high: int) -> bool:
	return (value is float or value is int) and is_finite(float(value)) and value >= low and value <= high and value == int(value)


static func _identifier(value: Variant) -> bool:
	return value is String and not value.is_empty() and value.length() <= 64


static func _ids(value: Variant, allowed: Array = []) -> bool:
	if not value is Array or value.size() > 64:
		return false
	var seen := {}
	for id in value:
		if not _identifier(id) or seen.has(id) or (not allowed.is_empty() and id not in allowed):
			return false
		seen[id] = true
	return true


static func _cell(value: Variant) -> bool:
	return value is Array and value.size() == 2 and whole(value[0], -32, 32) and whole(value[1], -32, 32)


static func valid_snapshot(data: Dictionary) -> bool:
	var milestone_keys: Array = []
	for milestone in Milestones.obtener_hitos():
		milestone_keys.append(milestone.clave)
	if data.get("current_milestone_id") not in milestone_keys or not _ids(data.get("completed_milestones"), milestone_keys):
		return false
	var sector: Variant = data.get("sector_size")
	if not whole(data.get("schema_version"), 1, 1) or not whole(data.get("credits"), 0, 2147483647) or not whole(sector, 3, 7) or int(sector) not in [3, 5, 7]:
		return false
	if not _ids(data.get("unlocked_blocks")) or not _ids(data.get("hardware_upgrades"), ["MEJORA_VELOCIDAD", "MEJORA_CINTA"]):
		return false
	if not _ids(data.get("unlocked_stations"), STATIONS) or BASE_STATION not in data.unlocked_stations:
		return false
	var astronauts: Variant = data.get("unlocked_astronauts")
	if not astronauts is Array or astronauts.size() > 5:
		return false
	var astro_ids := {}
	for id in astronauts:
		if not whole(id, 1, 5) or astro_ids.has(int(id)):
			return false
		astro_ids[int(id)] = true
	if not astro_ids.has(1):
		return false
	var checkpoint: Variant = data.get("checkpoint_state")
	if not checkpoint is Dictionary:
		return false
	if checkpoint.is_empty():
		return data.credits == 0 and data.current_milestone_id == milestone_keys[0] and data.completed_milestones.is_empty() and data.unlocked_blocks.is_empty() and data.hardware_upgrades.is_empty() and astronauts.size() == 1 and data.unlocked_stations == [BASE_STATION] and data.sector_size == 3
	return _valid_world(checkpoint, astro_ids, data.unlocked_stations)


static func _valid_world(world: Dictionary, astro_ids: Dictionary, station_ids: Array) -> bool:
	for key in ["pieces", "supply_cells"]:
		if not world.get(key) is Array or world[key].size() > 1024:
			return false
	for key in ["astronauts", "programs", "stations", "objectives"]:
		if not world.get(key) is Dictionary:
			return false
	if world.astronauts.size() != astro_ids.size() or world.programs.size() != astro_ids.size() or world.stations.size() != station_ids.size():
		return false
	for id in astro_ids:
		var astro: Variant = world.astronauts.get(str(id))
		var program: Variant = world.programs.get(str(id))
		if not astro is Dictionary or not _cell(astro.get("cell")) or not whole(astro.get("facing"), 0, 3) or not astro.has("held_piece"):
			return false
		if astro.held_piece != null and not _identifier(astro.held_piece):
			return false
		if not program is Array or program.size() > 4096:
			return false
		for block in program:
			if not block is Dictionary or not _identifier(block.get("command")) or not whole(block.get("parameter"), -2147483648, 2147483647):
				return false
	var cells := {}
	for piece in world.pieces:
		if not piece is Dictionary or not _identifier(piece.get("type")) or not _cell(piece.get("cell")):
			return false
		var cell := _vector(piece.cell)
		if cells.has(cell):
			return false
		cells[cell] = true
	for cell in world.supply_cells:
		if not _cell(cell):
			return false
	for id in station_ids:
		var values: Variant = world.stations.get(id)
		if not values is Dictionary:
			return false
		for key in STATION_FIELDS[id]:
			var value: Variant = values.get(key)
			match key:
				"stored_type":
					if not _identifier(value): return false
				"completed_stages":
					if not _ids(value) or value.size() > 6: return false
					for index in range(value.size()):
						if value[index] != "PIEZA_%d" % (index + 1): return false
				"diagnostic_run":
					if not value is bool: return false
				_:
					if not whole(value, 0, 2147483647): return false
	return whole(world.objectives.get("nuts_collected"), 0, 2147483647) and world.objectives.get("picked_up_in_milestone") is bool


static func _astros(world) -> Array:
	return [world.astronauta, world.astronauta_2, world.astronauta_3, world.astronauta_4, world.astronauta_5]


static func _canvases(game) -> Array:
	return [game.lienzo, game.lienzo_a2, game.lienzo_a3, game.lienzo_a4, game.lienzo_a5]


static func _stations(world) -> Dictionary:
	return {
		"MESON_PATAS": world.meson_patas, "MESON_SENSORES": world.meson_sensores,
		"MAQUINA_CINTA": world.maquina_cinta, "BANDEJA_INTERMEDIA": world.bandeja_intermedia,
		"MESA_SPIDO": world.mesa_spid, "COMPUERTA_ENTREGA": world.compuerta_entrega,
	}


static func _vector(cell: Array) -> Vector2i:
	return Vector2i(int(cell[0]), int(cell[1]))


static func capture(game) -> Dictionary:
	var world = game.mundo_3d
	var astros := _astros(world)
	var canvases := _canvases(game)
	var checkpoint := {"astronauts": {}, "programs": {}, "stations": {}, "pieces": [], "supply_cells": [],
		"objectives": {"nuts_collected": world.tuercas_recolectadas_sesion, "picked_up_in_milestone": game.ha_recogido_pieza_en_fase}}
	for id in game.astronautas_desbloqueados:
		var astro = astros[id - 1]
		var held = astro.pieza_en_mano
		checkpoint.astronauts[str(id)] = {"cell": [astro.grid_x, astro.grid_z], "facing": astro.orientacion_actual,
			"held_piece": held.tipo_pieza if is_instance_valid(held) else null}
		var program := []
		for block in canvases[id - 1].obtener_secuencia_comandos():
			program.append({"command": block.id_comando, "parameter": block.parametro_valor})
		checkpoint.programs[str(id)] = program
	for cell in world.celdas_suministro:
		checkpoint.supply_cells.append([cell.x, cell.y])
	for piece in world.contenedor_piezas.get_children():
		if piece is PiezaTaller and not piece.is_queued_for_deletion():
			var pos: Vector3 = piece.global_position
			checkpoint.pieces.append({"type": piece.tipo_pieza, "cell": [roundi(pos.x / 2.0), roundi(pos.z / 2.0)]})
	var stations := _stations(world)
	for id in game.estaciones_desbloqueadas:
		var values := {}
		for key in STATION_FIELDS[id]:
			values[key] = stations[id].get(STATION_FIELDS[id][key])
		checkpoint.stations[id] = values
	var completed := []
	for index in game.hitos_completados:
		completed.append(game.hitos[index].clave)
	return {"credits": game.creditos, "current_milestone_id": game.hitos[game.indice_hito_actual].clave,
		"completed_milestones": completed, "unlocked_blocks": game.bloques_adquiridos.duplicate(),
		"unlocked_astronauts": game.astronautas_desbloqueados.duplicate(), "unlocked_stations": game.estaciones_desbloqueadas.duplicate(),
		"hardware_upgrades": game.mejoras_hardware_adquiridas.duplicate(), "sector_size": world.tamano_sector_actual,
		"checkpoint_state": checkpoint, "schema_version": 1}


static func restore(game, data: Dictionary, commands: Dictionary) -> bool:
	if not valid_snapshot(data):
		return false
	var checkpoint: Dictionary = data.checkpoint_state
	if checkpoint.is_empty():
		return true
	for id in data.unlocked_blocks:
		if not commands.has(id):
			return false
	for program in checkpoint.programs.values():
		for block in program:
			if not commands.has(block.command):
				return false
	var world = game.mundo_3d
	game.creditos = int(data.credits)
	game.bloques_adquiridos.assign(data.unlocked_blocks)
	game.astronautas_desbloqueados.assign(data.unlocked_astronauts.map(func(id): return int(id)))
	game.estaciones_desbloqueadas.assign(data.unlocked_stations)
	game.mejoras_hardware_adquiridas.assign(data.hardware_upgrades)
	for index in range(game.hitos.size()):
		var key: String = game.hitos[index].clave
		if key == data.current_milestone_id:
			game.indice_hito_actual = index
		if key in data.completed_milestones:
			game.hitos_completados.append(index)
	world.actualizar_sector(int(data.sector_size))
	game._aplicar_hito_actual(false)
	var astros := _astros(world)
	var canvases := _canvases(game)
	for id in game.astronautas_desbloqueados:
		var astro = astros[id - 1]
		var saved: Dictionary = checkpoint.astronauts[str(id)]
		var spawn := Vector2i(astro.grid_x_inicial, astro.grid_z_inicial)
		var initial_position: Vector3 = astro.posicion_inicial
		var initial_rotation: Vector3 = astro.rotacion_inicial
		astro.configurar_inicio(_vector(saved.cell), int(saved.facing))
		astro.grid_x_inicial = spawn.x
		astro.grid_z_inicial = spawn.y
		astro.posicion_inicial = initial_position
		astro.rotacion_inicial = initial_rotation
		if saved.held_piece != null:
			var piece = Piece.instantiate()
			piece.tipo_pieza = saved.held_piece
			astro.slot_manos.add_child(piece)
			piece.position = Vector3.ZERO
			astro.pieza_en_mano = piece
		for block in checkpoint.programs[str(id)]:
			var info: Dictionary = commands[block.command]
			canvases[id - 1].agregar_comando(block.command, int(block.parameter), info.tit, info.prefijo, info.get("cat", "movimiento"), info.color)
	if "MEJORA_VELOCIDAD" in data.hardware_upgrades:
		for astro in astros:
			astro.tiempo_movimiento = 0.20
			astro.tiempo_giro = 0.14
	if "MEJORA_CINTA" in data.hardware_upgrades:
		world.maquina_cinta.tiempo_procesamiento = 0.5
	for piece in world.contenedor_piezas.get_children():
		world.contenedor_piezas.remove_child(piece)
		piece.queue_free()
	world.piezas_por_celda.clear()
	var sources := []
	for cell in checkpoint.supply_cells:
		sources.append({"celda": _vector(cell)})
	world._actualizar_cajas_suministros(sources)
	for piece in checkpoint.pieces:
		world.colocar_pieza_en(_vector(piece.cell), piece.type)
	var stations := _stations(world)
	for id in checkpoint.stations:
		var station = stations[id]
		var values: Dictionary = checkpoint.stations[id]
		for key in STATION_FIELDS[id]:
			if key != "completed_stages":
				station.set(STATION_FIELDS[id][key], values[key])
		if id == "MESA_SPIDO":
			station.restaurar_montaje(values.completed_stages)
		if id in ["MESON_PATAS", "MESON_SENSORES"]:
			station.producto_disponible = station.productos_almacenados > 0
		if station.has_method("_actualizar_estado_visual"):
			station._actualizar_estado_visual()
	world.tuercas_recolectadas_sesion = int(checkpoint.objectives.nuts_collected)
	game.ha_recogido_pieza_en_fase = checkpoint.objectives.picked_up_in_milestone
	game.actualizar_creditos_ui()
	game._actualizar_badge_spido()
	return true
