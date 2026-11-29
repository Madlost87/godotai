extends SceneTree
## Memory: regole (carte per livello, coppia → gioca ancora, carte diverse → turno dopo,
## fine partita, pareggi), disegni per tutte le parole, e il gioco vero comandato da un
## punto di contatto (qualsiasi sensore): girare con la mano ferma, turni, pannello F2,
## impostazioni ricordate, nuova partita.
## Nota: con "-s" le classi che usano l'autoload BodyInput si caricano con load().

const SCENE := "res://games/memory/memory.tscn"
const CONTROL_PORT := 42449
const SETTINGS := "user://test_memory.cfg"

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


func _initialize() -> void:
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	load("res://core/app/app_settings.gd").set("path", SETTINGS)
	_bi = root.get_node("BodyInput")
	_bi.simulator_fallback = false
	_bi.control_port = CONTROL_PORT
	_test_rules()
	await _test_game()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	quit(1 if _fail > 0 else 0)


## Indice della carta compagna di i (stesso oggetto), -1 se non c'è.
static func _mate(cards: Array, i: int) -> int:
	for j in cards.size():
		if j != i and cards[j]["item"] == cards[i]["item"]:
			return j
	return -1


## Una carta diversa da i (oggetto diverso) e non ancora trovata.
static func _other(cards: Array, i: int) -> int:
	for j in cards.size():
		if cards[j]["item"] != cards[i]["item"] and int(cards[j]["matched_by"]) < 0:
			return j
	return -1


func _test_rules() -> void:
	print("-- regole")
	var Rules: GDScript = load("res://games/memory/memory_rules.gd")
	var Pictures: GDScript = load("res://games/memory/memory_pictures.gd")
	for item: String in Rules.ITEMS:
		_check(Pictures.has_picture(item), "c'è il disegno di %s" % item)
	_check(Rules.ITEMS.size() >= Rules.MAX_PAIRS, "parole sufficienti per %d coppie" % Rules.MAX_PAIRS)
	var r: RefCounted = Rules.new()
	var rng := RandomNumberGenerator.new()
	for lv in [1, 2, 3]:
		rng.seed = 7
		r.new_game(2, lv, 5, rng)
		var faces := {}
		var ok: bool = r.cards.size() == 10
		for c: Dictionary in r.cards:
			faces[c["face"]] = int(faces.get(c["face"], 0)) + 1
			ok = ok and _mate(r.cards, r.cards.find(c)) >= 0
		var expect: Dictionary = {1: {"pic": 10}, 2: {"word": 10}, 3: {"pic": 5, "word": 5}}[lv]
		_check(ok and faces == expect, "livello %d: 5 coppie, facce %s" % [lv, str(faces)])
	r.new_game(9, 7, 50, rng)
	_check(r.players == 4 and r.level == 1 and r.pairs_count() == 12, "valori fuori misura riportati nei limiti")

	rng.seed = 3
	r.new_game(2, 3, 3, rng)
	var a := 0
	var b: int = _mate(r.cards, a)
	_check(r.cards[a]["face"] != r.cards[b]["face"], "livello 3: la coppia è disegno + parola")
	_check(r.flip(a) == "first" and not r.can_flip(a), "prima carta girata, non si rigira")
	_check(r.flip(b) == "match" and r.scores == [1, 0] and r.current == 0, "coppia: punto e gioca ancora")
	_check(r.flip(a) == "", "carta già trovata: non si gira")
	var c: int = _other(r.cards, a)
	var d: int = _other(r.cards, c)
	r.flip(c)
	_check(r.flip(d) == "miss" and r.phase == Rules.Phase.SHOWING, "carte diverse: restano scoperte")
	_check(not r.can_flip(_mate(r.cards, c)), "mentre si mostrano non si gira altro")
	r.hide_pair()
	_check(not r.cards[c]["up"] and not r.cards[d]["up"] and r.current == 1, "si rigirano e tocca al giocatore 2")
	var last := ""
	while r.phase != Rules.Phase.OVER:
		var i: int = r.cards.find(r.cards.filter(func(x: Dictionary) -> bool: return int(x["matched_by"]) < 0)[0])
		r.flip(i)
		last = r.flip(_mate(r.cards, i))
	_check(last == "over" and r.scores == [1, 2] and r.winners() == [1], "ultima coppia: fine, vince il giocatore 2")
	r.scores.assign([2, 2, 1])
	_check(r.winners() == [0, 1], "pareggio: due vincitori")


func _test_game() -> void:
	print("-- gioco")
	var game: Node2D = load(SCENE).instantiate()
	game.dwell_time = 0.25
	game.show_time = 0.6
	game.flip_time = 0.05
	root.add_child(game)
	await process_frame
	_check(game.manifest != null and game.manifest.is_valid(), "game.json valido")
	_check(game.players == 2 and game.level == 1 and game.pairs == 6 and game.rules.cards.size() == 12,
		"partenza: 2 giocatori, livello 1, 6 coppie")
	for i in game.rules.cards.size():
		for j in range(i + 1, game.rules.cards.size()):
			if game.card_rect(i).intersects(game.card_rect(j)):
				_check(false, "le carte %d e %d si sovrappongono" % [i, j])
	_check(game.card_rect(11).end.y <= root.get_visible_rect().size.y and game.card_rect(0).position.y >= game.banner_rect().end.y,
		"le carte stanno tutte sotto la scritta, dentro lo schermo")

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	game.new_game(rng)
	var cards: Array = game.rules.cards
	var a := 0
	var b: int = _mate(cards, a)
	await _touch(game.card_rect(a).get_center(), 0.5)
	_check(cards[a]["up"] and game.rules.phase == 1, "mano ferma su una carta: si gira")
	await _away(0.1)
	await _touch(game.card_rect(b).get_center(), 0.5)
	_check(int(cards[a]["matched_by"]) == 0 and int(cards[b]["matched_by"]) == 0 and game.rules.scores[0] == 1,
		"seconda carta uguale: coppia del giocatore 1")
	_check(game.rules.current == 0, "e gioca ancora il giocatore 1")
	await _away(0.1)
	var c: int = _other(cards, a)
	var d := -1
	for j in cards.size():
		if j != c and cards[j]["item"] != cards[c]["item"] and int(cards[j]["matched_by"]) < 0:
			d = j
			break
	await _touch(game.card_rect(c).get_center(), 0.5)
	await _away(0.1)
	await _touch(game.card_rect(d).get_center(), 0.45)
	_check(cards[c]["up"] and cards[d]["up"] and game.rules.phase == 2, "carte diverse: restano scoperte")
	await _away(0.9)
	_check(not cards[c]["up"] and not cards[d]["up"] and game.rules.current == 1, "poi si rigirano: tocca al giocatore 2")

	# Tastiera: frecce + ui_accept girano la carta scelta.
	game.key_cursor = -1
	var ev := InputEventAction.new()
	ev.action = &"ui_right"
	ev.pressed = true
	Input.parse_input_event(ev)
	await process_frame
	await process_frame
	_check(game.key_cursor == 0, "freccia: compare la scelta da tastiera")
	game.flip_card(game.key_cursor)
	_check(cards[0]["up"] == true, "carta già trovata resta scoperta")

	# Impostazioni dal pannello F2 e ricordate.
	var ids: Array = []
	for it: Dictionary in ActionPanelRef().items:
		ids.append(it["id"])
	_check(ids.has(&"mem_players") and ids.has(&"mem_level") and ids.has(&"mem_pairs") and ids.has(&"mem_new"),
		"voci nel pannello F2")
	game.set_players(3)
	game.set_level(3)
	game.set_pairs(4)
	_check(game.rules.players == 3 and game.rules.level == 3 and game.rules.cards.size() == 8 and game.rules.current == 0,
		"cambiate le impostazioni: nuova partita con 3 giocatori, livello 3, 4 coppie")
	var settings: GDScript = load("res://core/app/app_settings.gd")
	_check(int(settings.get_value("memory", "players", 0)) == 3 and int(settings.get_value("memory", "level", 0)) == 3
		and int(settings.get_value("memory", "pairs", 0)) == 4, "impostazioni ricordate")
	game.set_level(4)
	_check(game.level == 1, "dopo il livello 3 si torna al 1")

	# Partita fino in fondo, poi "Nuova partita" con la mano.
	game.set_level(1)
	cards = game.rules.cards
	while game.rules.phase != 3:
		var i: int = cards.find(cards.filter(func(x: Dictionary) -> bool: return int(x["matched_by"]) < 0)[0])
		game.flip_card(i)
		game.flip_card(_mate(cards, i))
	_check(game.rules.phase == 3 and game.rules.winners() == [0], "tutte le coppie trovate: fine partita")
	await _touch(game.again_rect().get_center(), 0.5)
	_check(game.rules.phase == 0 and game.rules.matched_count() == 0 and game.rules.cards.size() == 8,
		"mano su «Nuova partita»: si ricomincia")

	game.queue_free()
	await process_frame
	var again: Node2D = load(SCENE).instantiate()
	root.add_child(again)
	await process_frame
	_check(again.players == 3 and again.pairs == 4 and again.level == 1, "riaprendo il gioco le scelte restano")
	again.queue_free()
	await process_frame


func ActionPanelRef() -> Node:
	return root.get_node("ActionPanel")
