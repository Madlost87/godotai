extends SceneTree
## Pannello delle azioni (autoload ActionPanel, F2): pausa, navigazione, scelta della camera
## con il tracker (stato → comando set_camera), preferenza ricordata, voci dei giochi.

const CONTROL_PORT := 42460
const SETTINGS := "user://test_action_panel.cfg"

var _fail: int = 0
var _bi: Node
var _ap: CanvasLayer
var _rx := PacketPeerUDP.new()


func _check(cond: bool, msg: String) -> void:
	print(("  ok    " if cond else "  FAIL  ") + msg)
	if not cond:
		_fail += 1


func _press(action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	Input.parse_input_event(ev)
	await process_frame
	await process_frame


func _status(device: int, devices: Array, error := "") -> void:
	_bi.ingest_packet({"v": 1, "type": "status", "source": "camera", "device": device, "devices": devices,
		"size": [1280, 720], "caps": ["pose"], "running": ["PoseDetector"], "error": error})


## Comandi set_camera arrivati sulla porta di controllo (le sessioni si ignorano).
func _camera_commands() -> Array:
	var out: Array = []
	while _rx.get_available_packet_count() > 0:
		var msg: Variant = JSON.parse_string(_rx.get_packet().get_string_from_utf8())
		if msg is Dictionary and msg.get("type") == "set_camera":
			out.append(int(msg["device"]))
	return out


func _initialize() -> void:
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	var settings_script: GDScript = load("res://core/app/app_settings.gd")
	settings_script.set("path", SETTINGS)
	settings_script.set_value("altro", "x", 1)  # file presente, ma senza la camera
	_check(settings_script.get_value("camera", "name") == null and settings_script.get_value("camera", "name", "def") == "def",
		"impostazione mancante: valore di riserva, senza errori")
	_bi = root.get_node("BodyInput")
	_bi.simulator_fallback = false
	_bi.control_port = CONTROL_PORT
	_rx.bind(CONTROL_PORT, "127.0.0.1")
	_ap = root.get_node("ActionPanel")
	await _test_open_close()
	await _test_camera()
	await _test_game_items()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	quit(1 if _fail > 0 else 0)


func _test_open_close() -> void:
	print("-- apertura e navigazione")
	_check(not _ap.visible and InputMap.has_action(&"toggle_action_panel"), "chiuso all'avvio; azione toggle_action_panel")
	for id in [&"camera", &"fullscreen", &"screen", &"debug", &"menu", &"quit", &"close"]:
		_check(_ap.has_item(id), "voce %s" % id)
	await _press(&"toggle_action_panel")
	_check(_ap.visible and paused, "F2 apre il pannello e mette in pausa il gioco")
	_ap.selected = 0
	await _press(&"ui_down")
	await _press(&"ui_down")
	_check(_ap.selected == 2, "giù due volte: terza voce")
	await _press(&"ui_up")
	await _press(&"ui_up")
	await _press(&"ui_up")
	_check(_ap.selected == _ap.items.size() - 1, "su dalla prima: si gira all'ultima")
	var debug_before: bool = root.get_node("DebugOverlay").visible
	_ap.use_item(&"debug")
	_check(root.get_node("DebugOverlay").visible != debug_before, "voce pannello di debug: lo accende")
	_ap.use_item(&"debug")
	await _press(&"ui_cancel")
	_check(not _ap.visible and not paused, "Esc chiude e toglie la pausa")


func _test_camera() -> void:
	print("-- camera")
	_bi.ingest_packet({"v": 1, "players": []})  # sorgente UDP (c'è un tracker)
	var cams := [{"index": 0, "name": "HP FHD Camera"}, {"index": 2, "name": "USB Camera"}]
	_status(0, cams)
	await process_frame
	_camera_commands()
	_check(_ap.item_value(&"camera").begins_with("HP FHD Camera"), "mostra la camera in uso (%s)" % _ap.item_value(&"camera"))
	_ap.open()
	_ap.use_item(&"camera", 1)
	_check(_ap.item_value(&"camera").contains("USB Camera") and _ap.item_value(&"camera").contains("Invio"),
		"freccia: propone la camera USB, da confermare")
	await process_frame
	_check(_camera_commands().is_empty(), "solo scorrendo non cambia camera")
	_ap.use_item(&"camera")  # Invio
	await process_frame
	await process_frame
	_check(_camera_commands() == [2], "Invio: manda al tracker set_camera 2")
	_check(_ap.item_value(&"camera").contains("passo a USB Camera"), "in attesa che il tracker confermi")
	_check(load("res://core/app/app_settings.gd").get_value("camera", "name") == "USB Camera", "scelta ricordata per nome")
	_status(2, cams)
	_check(_ap.item_value(&"camera").begins_with("USB Camera"), "il tracker conferma: camera USB in uso")
	_ap.use_item(&"camera", 1)
	_ap.use_item(&"camera", 1)  # di nuovo sulla USB
	_check(not _ap.item_value(&"camera").contains("Invio"), "riproposta quella in uso: niente da confermare")
	_ap.close()

	# Al prossimo avvio (simulato) la camera ricordata viene rimessa se è collegata.
	_ap.set("_camera_restored", false)
	_status(0, [{"index": 0, "name": "HP FHD Camera"}, {"index": 4, "name": "USB Camera"}])
	await process_frame
	await process_frame
	_check(_camera_commands() == [4], "avvio: rimette la camera ricordata (ora /dev/video4)")
	_ap.set("_camera_restored", false)
	_ap.camera_requested = -1
	_status(0, [{"index": 0, "name": "HP FHD Camera"}])
	await process_frame
	await process_frame
	_check(_camera_commands().is_empty(), "camera ricordata scollegata: resta quella del portatile")
	_status(0, cams, "camera /dev/video2 non disponibile")
	_check(_ap.call("_footer_lines").any(func(l: Array) -> bool: return String(l[0]).contains("non disponibile")),
		"errore del tracker mostrato nel pannello")


func _test_game_items() -> void:
	print("-- voci dei giochi")
	var game := Node.new()
	root.add_child(game)
	var level := [0]
	_ap.add_item(&"difficolta", "Difficoltà", func() -> String: return ["facile", "media", "difficile"][level[0]],
		func(d: int) -> void: level[0] = clampi(level[0] + d, 0, 2), Callable(), game)
	_ap.add_item(&"gioco_2", "Seconda voce", Callable(), Callable(), func() -> void: pass, game)
	var ids: Array = _ap.items.map(func(it: Dictionary) -> StringName: return it["id"])
	_check(ids.find(&"difficolta") < ids.find(&"menu"), "la voce del gioco sta prima delle voci di sistema")
	_ap.use_item(&"difficolta", 1)
	_check(_ap.item_value(&"difficolta") == "media", "la voce del gioco funziona")
	game.queue_free()
	await process_frame
	_check(not _ap.has_item(&"difficolta") and not _ap.has_item(&"gioco_2"), "il gioco si chiude: tutte le sue voci spariscono")
