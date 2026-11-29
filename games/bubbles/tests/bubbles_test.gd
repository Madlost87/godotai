extends SceneTree
## Minigioco Bolle: partenza col braccio alzato, scoppio con la mano, punteggi, fine partita.
## Bubble non è citata per nome (dipende dall'autoload, vedi body_controls_test.gd).

enum Kind { NORMAL, GOLDEN, SPIKY }  # = Bubble.Kind

var _fail: int = 0
var _bi: Node
var _hand := Vector2(0.6, 0.7)  # mano destra di p1 (normalizzata)
const SETTINGS := "user://test_bubbles.cfg"


func _check(cond: bool, msg: String) -> void:
	print(("  ok    " if cond else "  FAIL  ") + msg)
	if not cond:
		_fail += 1


## Una bolla scoppiata viene liberata dopo l'animazione: liberata = scoppiata.
static func _popped(b: Variant) -> bool:
	return not is_instance_valid(b) or b.is_popped


func _packet() -> Dictionary:
	return {"v": 1, "players": [{
		"id": "p1",
		"pose": {
			"shoulder_l": [0.45, 0.5, 1.0], "shoulder_r": [0.55, 0.5, 1.0],
			"wrist_r": [_hand.x, _hand.y, 1.0], "wrist_l": [0.4, 0.75, 1.0],
		},
	}]}


func _run(seconds: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		_bi.ingest_packet(_packet())
		await process_frame


func _initialize() -> void:
	await process_frame
	var vp: Vector2 = root.get_visible_rect().size  # headless: 64×64, si lavora in proporzione
	var r := vp.y * 0.08
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	load("res://core/app/app_settings.gd").set("path", SETTINGS)
	_bi = root.get_node("BodyInput")
	_bi.simulator_fallback = false
	_bi.control_port = 42427
	var rx := PacketPeerUDP.new()
	rx.bind(42427, "127.0.0.1")
	var game: Node2D = load("res://games/bubbles/bubbles.tscn").instantiate()
	game.auto_spawn = false
	game.round_time = 2.0
	game.results_cooldown = 0.3
	root.add_child(game)
	var title: Label = game.get_node("HUD/Title")

	await process_frame
	_check(title.text.contains("Mettiti davanti"), "nessuno davanti alla camera: invito a mettersi davanti")
	var session: Variant = null
	for i in 30:
		if rx.get_available_packet_count() > 0:
			session = JSON.parse_string(rx.get_packet().get_string_from_utf8())
			break
		await process_frame
	_check(session is Dictionary and session["type"] == "session" and int(session["max_players"]) == 1, "chiede al tracker 1 giocatore")
	await _run(0.3)
	_check(game.state == 0 and title.text.contains("Alza un braccio"), "in attesa, con istruzioni")
	_hand = Vector2(0.6, 0.1)
	await _run(0.7)
	_check(game.state == 1, "braccio alzato: la partita parte")

	# Una bolla ferma lontano dalla mano, poi la mano ci va sopra.
	var b: Variant = game.spawn_bubble(Vector2(0.3, 0.6) * vp, Kind.NORMAL, r, 0.0)
	await _run(0.2)
	_check(not _popped(b), "bolla non toccata: intatta")
	_hand = Vector2(0.3, 0.6)
	await _run(0.3)
	_check(_popped(b) and game.score == 1, "mano sulla bolla: scoppia, +1")

	var spiky: Variant = game.spawn_bubble(Vector2(0.3, 0.6) * vp, Kind.SPIKY, r, 0.0)
	await _run(0.3)
	_check(_popped(spiky) and game.score == -2, "bolla spinosa: -3")

	var golden: Variant = game.spawn_bubble(Vector2(0.8, 0.2) * vp, Kind.GOLDEN, r, 0.0)
	_hand = Vector2(0.8, 0.2)
	await _run(0.3)
	_check(_popped(golden) and game.score == 1, "bolla dorata: +3")

	# Si gioca con la sola mano destra: una bolla sotto la mano sinistra resta intatta.
	var under_left: Variant = game.spawn_bubble(Vector2(0.4, 0.75) * vp, Kind.NORMAL, r, 0.0)
	await _run(0.3)
	_check(not _popped(under_left) and game.score == 1, "bolla sotto la mano sinistra: ignorata")
	_check(game.get_node("BodyColliders").get_part(&"p1", "hand_l") == null, "nessuna area sulla mano sinistra")
	under_left.queue_free()

	var rising: Variant = game.spawn_bubble(Vector2(0.1, 0.5) * vp, Kind.NORMAL, r * 0.6, vp.y * 4.0)
	var escaped: Array[bool] = [false]
	rising.escaped.connect(func(_b: Area2D) -> void: escaped[0] = true)
	await _run(0.4)
	_check(escaped[0], "bolla veloce esce dall'alto senza punti")

	_hand = Vector2(0.6, 0.75)  # braccio giù
	var t0 := Time.get_ticks_msec()
	while game.state == 1 and Time.get_ticks_msec() - t0 < 4000:
		await _run(0.1)
	_check(game.state == 2 and title.text.contains("Tempo scaduto") and title.text.contains("livello 1"), "fine partita: risultati con il livello")
	_check(game.get_bubbles().is_empty(), "bolle rimosse a fine partita")
	_check(game.best == 1 and title.text.contains("1 punti") and title.text.contains("record"), "record della sessione")
	await _run(0.5)
	_check(title.text.contains("giocare ancora"), "dopo la pausa: invito a rigiocare")
	_hand = Vector2(0.6, 0.1)
	await _run(0.7)
	_check(game.state == 1 and game.score == 0, "braccio alzato: nuova partita, punteggio azzerato")

	game.queue_free()
	await process_frame
	_check(_bi.get_session().is_empty(), "uscendo dal gioco la sessione viene tolta")
	rx.close()
	await _test_levels()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	quit(1 if _fail > 0 else 0)


## Livelli a tempo: ogni level_time si sale e tutto diventa più difficile; valori da F2.
func _test_levels() -> void:
	print("-- livelli")
	var game: Node2D = load("res://games/bubbles/bubbles.tscn").instantiate()
	game.auto_spawn = false
	root.add_child(game)
	await process_frame
	_check(game.round_time == 60.0 and game.level_time == 12.0, "di serie: 60 s, livello su ogni 12 s")
	_check(game.level_at(0.0) == 1 and game.level_at(11.9) == 1 and game.level_at(12.0) == 2 and game.level_at(59.0) == 5,
		"livelli 1→5 in 60 s")
	var s1: float = game.speed_ratio()
	var i1: float = game.spawn_interval()
	var k1: float = game.spiky_ratio()
	var r1: float = game.radius_scale()
	game.level = 3
	_check(is_equal_approx(game.speed_ratio(), s1 * 1.4) and is_equal_approx(game.spawn_interval(), i1 / 1.4),
		"livello 3: velocità +40%, bolle +40% (passi da 20%)")
	_check(is_equal_approx(game.spiky_ratio(), k1 + 0.06) and is_equal_approx(game.radius_scale(), r1 - 0.1),
		"livello 3: spinose +6 punti, bolle più piccole del 10%")
	game.level = 40
	_check(game.spiky_ratio() <= 0.4 and game.radius_scale() >= 0.5, "livelli altissimi: spinose e raggio nei limiti")

	# Partita vera, accorciata: il livello sale col tempo e si vede.
	game.round_time = 1.2
	game.level_time = 0.4
	game.start_round()
	_check(game.level == 1, "partenza: livello 1")
	await _run(0.5)
	var title: Label = game.get_node("HUD/Title")
	_check(game.level == 2 and title.text == "Livello 2", "dopo level_time: livello 2, con la scritta")
	_check(game.get_node("HUD/Score").text.contains("Livello  2"), "livello anche in alto a sinistra")
	await _run(0.5)
	_check(game.level == 3, "e poi livello 3")
	var b: Variant = game.spawn_bubble(Vector2(-100, -100))
	var k: float = b.speed / root.get_visible_rect().size.y / game.speed_ratio()
	_check(game.speed_ratio() > s1 and k >= 0.84 and k <= 1.16, "le bolle nuove usano la velocità del livello (più alta)")
	b.queue_free()
	_hand = Vector2(0.6, 0.75)
	await _run(0.4)
	_check(game.state == 2, "tempo finito")
	game.start_round()
	_check(game.level == 1, "nuova partita: si riparte dal livello 1")

	# Impostazioni dal pannello F2, nei limiti, salvate.
	var ids: Array = []
	for it: Dictionary in root.get_node("ActionPanel").items:
		ids.append(String(it["id"]))
	var all_there := true
	for it: Array in game.SETTINGS_ITEMS:
		all_there = all_there and ids.has("bubbles_" + it[0])
	_check(all_there, "tutte le impostazioni nel pannello F2")
	game.set_setting("level_time", 15)
	game.set_setting("speed_step", 35)
	game.set_setting("spiky_step", 99)
	_check(game.level_time == 15.0 and game.speed_step == 35 and game.spiky_step == 10, "cambiate (e tenute nei limiti)")
	game.queue_free()
	await process_frame
	var again: Node2D = load("res://games/bubbles/bubbles.tscn").instantiate()
	root.add_child(again)
	await process_frame
	_check(again.level_time == 15.0 and again.speed_step == 35 and again.spiky_step == 10 and again.round_time == 60.0,
		"riaprendo il gioco le impostazioni restano")
	again.queue_free()
	await process_frame
