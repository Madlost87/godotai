extends SceneTree
## Torna dalla mamma: livelli (tutti risolvibili, soluzione entro lo zaino), regole del
## riccetto, e il gioco vero comandato da punti di contatto (qualsiasi sensore):
## cesta → zaino, zaino → cesta, Vai, vittoria e turno, errore e debug, pannello F2.
## Nota: con "-s" le classi che usano l'autoload BodyInput si caricano con load().

const SCENE := "res://games/torna_mamma/torna_mamma.tscn"
const CONTROL_PORT := 42447
const SETTINGS := "user://test_torna_mamma.cfg"

var _fail: int = 0
var _bi: Node


func _check(cond: bool, msg: String) -> void:
	print(("  ok    " if cond else "  FAIL  ") + msg)
	if not cond:
		_fail += 1


## Un punto di contatto fermo in `pos` (pixel della viewport) per `seconds`.
func _touch(pos: Vector2, seconds: float) -> void:
	var vp: Vector2 = root.get_visible_rect().size
	var n := pos / vp
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		_bi.ingest_packet({"v": 1, "caps": ["effectors"], "players": [
			{"id": "p1", "effectors": {"e0": [n.x, n.y, 1.0]}}]})
		await process_frame


func _away(seconds: float) -> void:
	await _touch(Vector2(-500, -500), seconds)


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _initialize() -> void:
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	load("res://core/app/app_settings.gd").set("path", SETTINGS)
	_bi = root.get_node("BodyInput")
	_bi.simulator_fallback = false
	_bi.control_port = CONTROL_PORT
	_test_levels()
	_test_rules()
	await _test_game()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	quit(1 if _fail > 0 else 0)


func _test_levels() -> void:
	print("-- livelli")
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://games/torna_mamma/levels.json"))
	var runner: RefCounted = load("res://games/torna_mamma/program_runner.gd").new()
	for track in ["piccola", "grande"]:
		var list: Array = data["tracks"][track]
		_check(list.size() >= 5, "%s: %d livelli" % [track, list.size()])
		for i in list.size():
			var lv: Dictionary = list[i]
			var name := "%s %d «%s»" % [track, i + 1, lv["title"]]
			var err: String = runner.load_map(lv["map"])
			var sol: Array = lv["solution"]
			var res: Dictionary = runner.run(sol) if err == "" else {}
			var ok_symbols := sol.all(func(s: String) -> bool: return lv["symbols"].has(s))
			_check(err == "" and res.get("ok", false) and sol.size() <= int(lv["slots"]) and ok_symbols,
				"%s: la soluzione arriva dalla mamma, sta nello zaino e usa i simboli della cesta" % name)
			if lv.has("preset"):
				_check(not runner.run(lv["preset"])["ok"], "%s: lo zaino già pieno ha davvero un errore" % name)
	# le più piccole: niente sinistra
	for lv: Dictionary in data["tracks"]["piccola"]:
		_check(not lv["symbols"].has("left"), "piccola «%s»: niente freccia a sinistra" % lv["title"])


func _test_rules() -> void:
	print("-- regole")
	var r: RefCounted = load("res://games/torna_mamma/program_runner.gd").new()
	r.load_map(["S.B.M", "....."])
	var res: Dictionary = r.run(["right", "right"])
	_check(not res["ok"] and res["fail_step"] == 1 and res["reason"] == "cespuglio", "contro il cespuglio si ferma al secondo simbolo")
	_check(r.run(["up"])["reason"] == "bordo", "fuori dal prato: bordo")
	_check(r.run(["right"])["reason"] == "lontano" and r.run(["right"])["fail_step"] == 1, "zaino finito prima della mamma: lontano")
	_check(r.run(["right", "jump"])["reason"] == "cespuglio", "il cespuglio non si salta")
	r.load_map(["S.W.M"])
	_check(r.run(["right", "right"])["reason"] == "ruscello", "nel ruscello non si cammina")
	var j: Dictionary = r.run(["right", "jump", "right", "right", "right"])
	_check(j["ok"] and j["steps"].size() == 3 and j["steps"][1]["kind"] == "jump", "la carezza fa saltare il ruscello; arrivato, il resto non serve")
	r.load_map([".*.", "S.M"])
	_check(r.run(["up", "right", "down", "right"])["flowers"] == 1, "raccoglie il fiore")
	_check(r.load_map(["S.X.M"]) != "" and r.load_map(["S..."]) != "", "mappe sbagliate: errore chiaro")


func _test_game() -> void:
	print("-- gioco")
	var rx := PacketPeerUDP.new()
	rx.bind(CONTROL_PORT, "127.0.0.1")
	var game: Node2D = load(SCENE).instantiate()
	game.step_time = 0.05
	game.win_time = 0.2
	game.fail_time = 0.2
	game.dwell_time = 0.3
	root.add_child(game)
	await process_frame
	_check(game.manifest != null and game.manifest.is_valid(), "game.json valido")
	_check(game.load_error == "", "livelli caricati (%s)" % game.load_error)
	var session: Variant = null
	for i in 30:
		if rx.get_available_packet_count() > 0:
			session = JSON.parse_string(rx.get_packet().get_string_from_utf8())
			break
		await process_frame
	_check(session is Dictionary and session.get("type") == "session", "sessione mandata al tracker")
	_check(game.track == "piccola" and game.progress["piccola"] == 0 and game.mode == "turni", "parte la piccola, primo livello, a turno")

	# cesta → zaino con la mano ferma (primo livello: solo carote, 3 per arrivare)
	await _touch(game.basket_rect(0).get_center(), 0.45)
	_check(game.program.size() == 1 and game.program[0] == "right", "mano ferma sulla carota: va nello zaino")
	await _touch(game.basket_rect(0).get_center(), 0.7)
	_check(game.program.size() == 1, "tenendo la mano ferma lì non se ne aggiungono altre")
	await _away(0.1)
	await _touch(game.basket_rect(0).get_center(), 0.45)
	_check(game.program.size() == 2, "tolta la mano e rimessa: se ne aggiunge un'altra")
	await _away(0.2)
	# zaino → cesta
	await _touch(game.slot_rect(1).get_center(), 0.45)
	await _away(0.2)
	_check(game.program.size() == 1, "mano ferma su un simbolo dello zaino: torna nella cesta")
	game.add_symbol("right")
	game.add_symbol("up")
	_check(game.program.size() == 2, "nella cesta del primo livello non c'è la mela: non si aggiunge")
	game.add_symbol("right")
	# Vai con la mano sul pulsante
	await _touch(game.go_rect().get_center(), 0.45)
	await _away(0.1)
	_check(game.state != game.State.EDIT, "mano ferma su VAI!: il riccetto parte")
	await _wait(0.6)
	_check(game.track == "grande" and game.progress["piccola"] == 1, "arrivato dalla mamma: tocca alla grande, la piccola passa al livello 2")
	_check(int(load("res://core/app/app_settings.gd").get_value("torna_mamma", "level_piccola", 0)) == 1, "progressi ricordati")

	# errore: il simbolo dove si ferma lampeggia, lo zaino resta per aggiustarlo
	game.load_level("grande", 0)  # S.W..M
	for s in ["right", "right", "right"]:
		game.add_symbol(s)
	game.start_run()
	await _wait(0.3)
	_check(game.state == game.State.FAIL or game.fail_slot == 1, "contro il ruscello: si ferma")
	await _wait(0.3)
	_check(game.state == game.State.EDIT and game.fail_slot == 1 and game.program.size() == 3,
		"si riprova: lo zaino resta e il secondo simbolo lampeggia")
	game.remove_symbol(1)
	game.program.insert(1, "jump")
	game.add_symbol("right")
	game.start_run()
	await _wait(0.7)
	_check(game.track == "piccola" and game.progress["grande"] == 1, "aggiustato con la carezza: arriva, e torna il turno della piccola")

	# livello con lo zaino già pieno (da aggiustare)
	game.load_level("grande", 2)
	_check(game.program.size() == 4, "livello «aggiusta lo zaino»: lo zaino arriva già pieno")

	# una mano sola: con due mani sul prato c'è un solo cursore
	var bc: Node = game.get_node("BodyColliders")
	_check(bc.single_effector and bc.play_part == "hand_r", "una mano sola (la destra con lo scheletro)")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 300:
		_bi.ingest_packet({"v": 1, "caps": ["effectors"], "players": [
			{"id": "p1", "effectors": {"e0": [0.3, 0.7, 1.0]}}, {"id": "p2", "effectors": {"e0": [0.6, 0.7, 1.0]}}]})
		await process_frame
	_check(bc.get_parts().size() == 1, "due mani in gioco: un solo cursore attivo")
	await _away(0.4)

	# pannello F2
	var ap: Node = root.get_node("ActionPanel")
	_check(ap.has_item(&"tm_mode") and ap.has_item(&"tm_level") and ap.has_item(&"tm_clear"), "voci del gioco nel pannello F2")
	ap.use_item(&"tm_mode", 1)
	_check(game.mode == "piccola" and game.track == "piccola", "F2: solo la piccola")
	game.load_level("piccola", 0)
	for s in ["right", "right", "right"]:
		game.add_symbol(s)
	game.start_run()
	await _wait(0.6)
	_check(game.track == "piccola", "solo la piccola: dopo la vittoria resta il suo turno")
	ap.use_item(&"tm_clear")
	game.add_symbol("right")
	ap.use_item(&"tm_clear")
	_check(game.program.is_empty(), "F2: svuota lo zaino")

	game.queue_free()
	await process_frame
	_check(not ap.has_item(&"tm_mode"), "gioco chiuso: le sue voci spariscono dal pannello")
	rx.close()
