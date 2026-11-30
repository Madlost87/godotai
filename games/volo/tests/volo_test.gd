extends SceneTree
## Vola!: lettura delle ali dalle braccia (aperte, inclinate, su, giù, chiuse), partenza
## a braccia aperte, volo, anelli presi e mancati, pausa a braccia chiuse, livelli a tempo,
## impostazioni F2 salvate, frecce.
## Nota: con "-s" le classi che usano l'autoload BodyInput si caricano con load().

const SCENE := "res://games/volo/volo.tscn"
const CONTROL_PORT := 42441
const SETTINGS := "user://test_volo.cfg"

## Pose di prova (normalizzate): spalle fisse, polsi e gomiti cambiano.
const OPEN := {"wl": Vector2(0.25, 0.4), "wr": Vector2(0.75, 0.4)}
const TILT_RIGHT := {"wl": Vector2(0.26, 0.3), "wr": Vector2(0.74, 0.5)}
const TILT_LEFT := {"wl": Vector2(0.26, 0.5), "wr": Vector2(0.74, 0.3)}
const UP := {"wl": Vector2(0.27, 0.25), "wr": Vector2(0.73, 0.25)}
const DOWN := {"wl": Vector2(0.27, 0.55), "wr": Vector2(0.73, 0.55)}
const CLOSED := {"wl": Vector2(0.47, 0.65), "wr": Vector2(0.53, 0.65)}

var _fail: int = 0
var _bi: Node
var _pose: Dictionary = OPEN


func _check(cond: bool, msg: String) -> void:
	print(("  ok    " if cond else "  FAIL  ") + msg)
	if not cond:
		_fail += 1


func _packet(pose: Dictionary) -> Dictionary:
	var sl := Vector2(0.45, 0.4)
	var sr := Vector2(0.55, 0.4)
	var wl: Vector2 = pose["wl"]
	var wr: Vector2 = pose["wr"]
	var el := (sl + wl) * 0.5
	var er := (sr + wr) * 0.5
	var pts := {"shoulder_l": sl, "shoulder_r": sr, "elbow_l": el, "elbow_r": er, "wrist_l": wl, "wrist_r": wr,
		"nose": Vector2(0.5, 0.3), "hip_l": Vector2(0.47, 0.65), "hip_r": Vector2(0.53, 0.65)}
	var out := {}
	for k: String in pts:
		out[k] = [pts[k].x, pts[k].y, 1.0]
	return {"v": 1, "caps": ["pose"], "players": [{"id": "p1", "pose": out}]}


func _run(seconds: float, pose: Dictionary = {}) -> void:
	if not pose.is_empty():
		_pose = pose
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		_bi.ingest_packet(_packet(_pose))
		await process_frame


func _initialize() -> void:
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	load("res://core/app/app_settings.gd").set("path", SETTINGS)
	_bi = root.get_node("BodyInput")
	_bi.simulator_fallback = false
	_bi.control_port = CONTROL_PORT
	var rx := PacketPeerUDP.new()
	rx.bind(CONTROL_PORT, "127.0.0.1")
	await _test_wings()

	var game: Node2D = load(SCENE).instantiate()
	game.auto_spawn = false
	root.add_child(game)
	await process_frame
	_check(game.manifest != null and game.manifest.is_valid(), "game.json valido (%s)" % (
		"; ".join(game.manifest.errors) if game.manifest != null else "manca"))
	var session: Variant = null
	for i in 30:
		if rx.get_available_packet_count() > 0:
			session = JSON.parse_string(rx.get_packet().get_string_from_utf8())
			break
		await process_frame
	_check(session is Dictionary and session.get("type") == "session" and "pose" in session.get("requires", []),
		"sessione al tracker: serve la pose")
	await _test_flight(game)
	await _test_levels(game)
	await _test_settings(game)
	rx.close()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	quit(1 if _fail > 0 else 0)


func _test_wings() -> void:
	print("-- ali")
	var Wings: GDScript = load("res://games/volo/wings.gd")
	var read := func(pose: Dictionary) -> Dictionary:
		_bi.ingest_packet(_packet(pose))
		return Wings.read(_bi.get_player(&"p1"))
	var w: Dictionary = await _read_after(read, OPEN)
	_check(w["ok"] and w["open"] and absf(rad_to_deg(w["roll"])) < 2.0 and absf(w["lift"]) < 0.1, "braccia aperte e orizzontali: dritto")
	w = await _read_after(read, TILT_RIGHT)
	_check(w["open"] and rad_to_deg(w["roll"]) > 6.0, "braccio destro più basso: virata a destra (%.0f°)" % rad_to_deg(w["roll"]))
	w = await _read_after(read, TILT_LEFT)
	_check(rad_to_deg(w["roll"]) < -6.0, "braccio sinistro più basso: virata a sinistra")
	w = await _read_after(read, UP)
	_check(w["open"] and w["lift"] > 0.2, "braccia sopra le spalle: su (%.2f)" % w["lift"])
	w = await _read_after(read, DOWN)
	_check(w["open"] and w["lift"] < -0.2, "braccia verso i fianchi: giù (%.2f)" % w["lift"])
	w = await _read_after(read, CLOSED)
	_check(w["ok"] and not w["open"], "braccia chiuse: non vola")
	_check(Wings.axis(0.1, 0.2, 0.8) == 0.0 and is_equal_approx(Wings.axis(0.5, 0.2, 0.8), 0.5) and Wings.axis(-2.0, 0.2, 0.8) == -1.0,
		"comando: zona morta, metà, pieno")


## Manda la pose per qualche frame (il filtro della pose deve assestarsi) e legge le ali.
func _read_after(read: Callable, pose: Dictionary) -> Dictionary:
	var w: Dictionary = {}
	for i in 30:
		w = read.call(pose)
		await process_frame
	return w


func _test_flight(game: Node2D) -> void:
	print("-- volo")
	var title: Label = game.get_node("HUD/Title")
	await _run(0.2, CLOSED)
	_check(game.state == 0 and title.text.contains("Apri le braccia"), "in attesa: invito ad aprire le braccia")
	await _run(0.9, OPEN)
	_check(game.state == 1, "braccia aperte: si parte")
	game.bird = game.home()
	var start: Vector2 = game.bird
	await _run(0.5, TILT_RIGHT)
	_check(game.bird.x > start.x + 1.0 and absf(game.bird.y - start.y) < (game.bird.x - start.x) * 0.5, "inclinato a destra: va a destra")
	var p: Vector2 = game.bird
	await _run(0.6, TILT_LEFT)
	_check(game.bird.x < p.x - 1.0, "inclinato a sinistra: va a sinistra")
	game.bird = game.home()
	await _run(0.5, UP)
	_check(game.bird.y < game.home().y - 1.0, "braccia alte: sale")
	game.bird = game.home()
	await _run(0.5, DOWN)
	_check(game.bird.y > game.home().y + 1.0, "braccia basse: scende")
	await _run(0.3, OPEN)
	_check(game.steer.length() < 0.1, "braccia aperte e dritte: si plana dritto")
	await _run(3.0, TILT_RIGHT)
	_check(game.fly_area().has_point(game.bird) or game.bird.x == game.fly_area().end.x, "non esce dallo schermo")

	# Anelli: preso se si è dentro quando arriva, se no mancato.
	game.approach_time = 0.3
	await _run(0.1, OPEN)
	game.rings.clear()
	game.spawn_ring(game.bird)
	await _run(0.5)
	_check(game.score == 1, "anello arrivato con l'uccellino dentro: preso")
	var far: Vector2 = game.fly_area().position if game.bird.distance_to(game.fly_area().position) > game.ring_radius() * 2.0 else game.fly_area().end
	game.spawn_ring(far)
	await _run(0.5)
	_check(game.score == 1, "anello lontano: mancato")

	# Pausa a braccia chiuse: il tempo si ferma.
	await _run(0.6, CLOSED)
	var t: float = game.time_left
	await _run(0.3)
	_check(game.paused and game.time_left == t and title.text.contains("Pausa"), "braccia chiuse: pausa, il tempo è fermo")
	await _run(0.2, OPEN)
	_check(not game.paused and game.time_left < t, "riaperte: si riparte")

	# Frecce (senza camera o per provare).
	await _run(0.1, CLOSED)
	Input.action_press(&"ui_up")
	game.bird = game.home()
	await _run(0.4)
	Input.action_release(&"ui_up")
	_check(game.bird.y < game.home().y - 1.0 and not game.paused, "freccia su: sale (e non è pausa)")


func _test_levels(game: Node2D) -> void:
	print("-- livelli")
	_check(game.level_at(0.0) == 1 and game.level_at(12.0) == 2 and game.level_at(59.0) == 5, "di serie: livelli 1→5 in 60 s")
	game.approach_time = 3.0
	game.level = 1
	var a1: float = game.approach_duration()
	var s1: float = game.spawn_interval()
	var r1: float = game.ring_radius()
	game.level = 3
	_check(is_equal_approx(game.approach_duration(), a1 / 1.3) and is_equal_approx(game.spawn_interval(), s1 / 1.3)
		and is_equal_approx(game.ring_radius(), r1 * 0.9), "livello 3: anelli +30% veloci e frequenti, 10% più piccoli")
	game.level = 50
	_check(game.ring_radius() >= r1 * 0.5 - 0.001, "livelli altissimi: anelli mai sotto metà")
	game.round_time = 1.0
	game.level_time = 0.35
	game.start_round()
	await _run(0.45, OPEN)
	_check(game.level == 2 and game.get_node("HUD/Title").text == "Livello 2", "dopo level_time: livello 2, con la scritta")
	await _run(0.8)
	_check(game.state == 2 and game.get_node("HUD/Title").text.contains("Tempo scaduto"), "tempo finito: risultati")
	game.start_round()
	_check(game.level == 1 and game.score == 0, "nuova partita: livello 1, zero anelli")


func _test_settings(game: Node2D) -> void:
	print("-- impostazioni")
	var ids: Array = []
	for it: Dictionary in root.get_node("ActionPanel").items:
		ids.append(String(it["id"]))
	var all_there := true
	for it: Array in game.SETTINGS_ITEMS:
		all_there = all_there and ids.has("volo_" + it[0])
	_check(all_there, "tutte le impostazioni nel pannello F2")
	game.set_setting("sensitivity", 150)
	game.set_setting("level_time", 99)
	_check(game.sensitivity == 150 and game.level_time == 30.0, "cambiate (e tenute nei limiti)")
	game.queue_free()
	await process_frame
	var again: Node2D = load(SCENE).instantiate()
	root.add_child(again)
	await process_frame
	_check(again.sensitivity == 150 and again.level_time == 30.0 and again.round_time == 60.0, "riaprendo il gioco restano")
	again.queue_free()
	await process_frame
