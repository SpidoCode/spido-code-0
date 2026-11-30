extends Control

const ESCENA_JUEGO := "res://escenas/principal.tscn"
const ESCENA_AUTH := "res://escenas/auth.tscn"

@onready var dialogo: AcceptDialog = $Dialogo
@onready var boton_cuenta: Button = $PanelPerfil/ContenedorPerfil/ButtonLogin
@onready var identidad: Label = $PanelPerfil/ContenedorPerfil/Identidad
@onready var boton_jugar: Button = $PanelMenu/ContenedorPrincipal/BotonJugar

func _ready() -> void:
	preload("res://scripts/primary_button.gd").apply(dialogo.get_ok_button())
	AuthService.session_changed.connect(_actualizar_perfil)
	AuthService.busy_changed.connect(_actualizar_perfil)
	ProgressService.changed.connect(_actualizar_partida)
	_actualizar_perfil()
	_actualizar_partida()
	boton_jugar.grab_focus()
	if ProgressService.state == "unloaded":
		ProgressService.load_progress()

func _on_boton_jugar_pressed() -> void:
	match ProgressService.state:
		"guest", "ready":
			get_tree().change_scene_to_file(ESCENA_JUEGO)
		"new":
			if await ProgressService.start_new():
				get_tree().change_scene_to_file(ESCENA_JUEGO)
		"unloaded", "error":
			ProgressService.load_progress()


func _actualizar_partida() -> void:
	boton_jugar.disabled = ProgressService.state == "loading"
	boton_jugar.tooltip_text = ProgressService.message
	match ProgressService.state:
		"ready": boton_jugar.text = "CONTINUAR PARTIDA"
		"loading": boton_jugar.text = "Cargando partida…"
		"error": boton_jugar.text = "Reintentar carga"
		_: boton_jugar.text = "Nueva Partida"
	if ProgressService.state == "error" and not ProgressService.message.is_empty():
		dialogo.title = "Progreso de partida"
		dialogo.dialog_text = ProgressService.message
		dialogo.popup_centered()

func _on_boton_login_pressed() -> void:
	if AuthService.is_busy():
		return
	if AuthService.get_current_user().is_empty():
		get_tree().change_scene_to_file(ESCENA_AUTH)
		return
	var error := await AuthService.sign_out()
	if not error.is_empty() and is_inside_tree():
		dialogo.title = "Cerrar sesión"
		dialogo.dialog_text = error
		dialogo.popup_centered()

func _actualizar_perfil() -> void:
	var usuario := AuthService.get_current_user()
	identidad.visible = not usuario.is_empty()
	identidad.text = usuario.get("email", "")
	identidad.tooltip_text = identidad.text
	boton_cuenta.text = "Iniciar sesión" if usuario.is_empty() else "Cerrar sesión"
	boton_cuenta.disabled = AuthService.is_busy()

func _on_boton_configuracion_pressed() -> void:
	var menu := preload("res://scripts/menu_configuracion.gd").new()
	$PanelMenu.hide()
	$PanelPerfil.hide()
	add_child(menu)
	menu.tree_exited.connect(func():
		if not is_inside_tree():
			return
		$PanelMenu.show()
		$PanelPerfil.show()
		$PanelMenu/ContenedorPrincipal/BotonConfiguracion.grab_focus()
	)

func _on_boton_salir_pressed() -> void:
	get_tree().quit()
