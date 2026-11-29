extends SceneTree
## BodyMetrics, BodyMetrics.Baseline, GestureController, BodyColliders, TrackingQuality.
## Nota: con "-s" lo script di test viene compilato prima che esista l'autoload
## BodyInput, quindi le classi che lo usano (GestureController, BodyColliders) si
## caricano a runtime con load() invece di citarle per nome.

## Dimensione usata per i PlayerState costruiti a mano. La viewport headless invece è
## fissa (64×64), quindi i test che passano da BodyInput lavorano in proporzione.
const SIZE := Vector2i(1152, 648)
const BODY_LAYER := 2
const GestureScript := "res://core/controllers/gesture_controller.gd"
const CollidersScript := "res://core/body/body_colliders.gd"

var _fail: int = 0


func _check(cond: bool, msg: String) -> void:
	print(("  ok    " if cond else "  FAIL  ") + msg)
	if not cond:
		_fail += 1


## PlayerState "fresco" (niente filtro: il primo campione passa invariato).
static func state(pose: Dictionary, id: StringName = &"p1") -> PlayerState:
	var p := PlayerState.new(id)
	p.screen_size = Vector2(SIZE)
	var arr := {}
	for k: String in pose:
		var v: Vector2 = pose[k]
		arr[k] = [v.x, v.y, 1.0]
	p.apply({"id": String(id), "pose": arr}, 0.0, 1.0, 10.0)
	return p


## Busto standard (vista a specchio: destra della persona a destra sullo schermo).
static func body(right_hand: Vector2, left_hand := Vector2(0.4, 0.7), shift := 0.0) -> Dictionary:
	return {
		"id": "p1",
		"pose": {
			"shoulder_l": [0.45 + shift, 0.5, 1.0], "shoulder_r": [0.55 + shift, 0.5, 1.0],
			"elbow_r": [0.58 + shift, 0.4, 1.0], "wrist_r": [right_hand.x, right_hand.y, 1.0],
			"wrist_l": [left_hand.x, left_hand.y, 1.0], "hip_c": [0.5, 0.8, 1.0],
		},
	}


func _initialize() -> void:
	await process_frame
	var bi: Node = root.get_node("BodyInput")
	bi.simulator_fallback = false
	_test_metrics()
	_test_baseline()
	await _test_gesture(bi)
	await _test_colliders(bi)
	await _test_dwell_target(bi)
	quit(1 if _fail > 0 else 0)


func _test_metrics() -> void:
	print("-- BodyMetrics")
	var p := state({
		"shoulder_l": Vector2(0.45, 0.5), "shoulder_r": Vector2(0.55, 0.5), "hip_c": Vector2(0.5, 0.8),
		"wrist_r": Vector2(0.6, 0.2), "index_r": Vector2(0.62, 0.16), "wrist_l": Vector2(0.4, 0.7),
	})
	_check(is_equal_approx(BodyMetrics.shoulder_width(p), 115.2), "larghezza spalle in pixel")
	_check(BodyMetrics.hand_center(p, "r").is_equal_approx(Vector2(0.61, 0.18) * Vector2(SIZE)), "senza gomito: centro mano tra polso e indice")
	var with_elbow := state({"elbow_r": Vector2(0.5, 0.5), "wrist_r": Vector2(0.6, 0.3), "index_r": Vector2(0.7, 0.3)})
	_check(BodyMetrics.hand_center(with_elbow, "r").is_equal_approx(Vector2(0.63, 0.24) * Vector2(SIZE)),
		"con il gomito: avambraccio prolungato del 30%% oltre il polso (stabile anche se l'indice va e viene)")
	_check(absf(BodyMetrics.torso_lean(p)) < 0.001, "busto dritto → lean 0")
	_check(BodyMetrics.arm_raised(p, "r") == 1.0, "braccio destro alzato → 1")
	_check(BodyMetrics.arm_raised(p, "l") == 0.0, "braccio sinistro giù → 0")
	_check(absf(BodyMetrics.arms_spread(p) - 3.6) < 0.05, "braccia aperte ~3.6 larghezze spalle")
	_check(BodyMetrics.arm_angle(p, "r") < -PI / 3.0, "angolo braccio destro verso l'alto")

	var leaning := state({"shoulder_l": Vector2(0.55, 0.5), "shoulder_r": Vector2(0.65, 0.5), "hip_c": Vector2(0.5, 0.8)})
	_check(BodyMetrics.torso_lean(leaning) > 0.2, "spalle spostate a destra → lean positivo")
	var no_hips := state({"shoulder_l": Vector2(0.45, 0.5), "shoulder_r": Vector2(0.55, 0.55)})
	_check(BodyMetrics.torso_lean(no_hips) > 0.2, "senza anche: spalla destra più bassa → lean positivo")
	var head_only := state({"nose": Vector2(0.5, 0.3)})
	_check(is_nan(BodyMetrics.arm_raised(head_only, "r")) and is_nan(BodyMetrics.torso_lean(head_only)), "punti mancanti → NAN")
	_check(not BodyMetrics.has_hand(head_only, "l"), "has_hand falso senza polso")
	var index_only := state({"index_r": Vector2(0.7, 0.3)})
	_check(BodyMetrics.has_hand(index_only, "r") and BodyMetrics.hand_center(index_only, "r").is_equal_approx(Vector2(0.7, 0.3) * Vector2(SIZE)),
		"solo l'indice: la mano c'è ed è sull'indice")
	_check(BodyMetrics.effectors(index_only).has("hand_r"), "solo l'indice: effettore hand_r presente")
	var draw: Node2D = load("res://core/body/body_debug_draw.gd").new()
	draw.dim_side = "l"
	_check(draw.is_dimmed(&"wrist_l") and draw.is_dimmed(&"elbow_l") and draw.is_dimmed(&"hand_l.wrist"),
		"scheletro: braccio sinistro attenuato")
	_check(not draw.is_dimmed(&"wrist_r") and not draw.is_dimmed(&"shoulder_l"), "scheletro: destra e spalle a colori")
	draw.free()

	_test_marker_effectors()
	_test_hands_face()
	_test_tracking_quality()


## PlayerState con pose e marker (x, y normalizzati).
static func with_marker(pose: Dictionary, marker: Vector2) -> PlayerState:
	var p := state(pose)
	p.apply({"id": "p1", "marker": {"x": marker.x, "y": marker.y, "area": 0.004}}, 0.0, 1.0, 10.0)
	return p


func _test_marker_effectors() -> void:
	print("-- marker colorati come effettori")
	var hands := {"wrist_r": Vector2(0.7, 0.3), "wrist_l": Vector2(0.3, 0.7)}
	var right := BodyMetrics.effectors(with_marker(hands, Vector2(0.72, 0.27)))
	_check((right["hand_r"] as Vector2).is_equal_approx(Vector2(0.72, 0.27) * Vector2(SIZE)) and right.size() == 2,
		"marker nella mano destra: hand_r è il marker, la sinistra resta")
	var left := BodyMetrics.effectors(with_marker(hands, Vector2(0.31, 0.68)))
	_check((left["hand_l"] as Vector2).is_equal_approx(Vector2(0.31, 0.68) * Vector2(SIZE)),
		"marker nella mano sinistra: sostituisce hand_l")
	var only := PlayerState.new(&"red")
	only.screen_size = Vector2(SIZE)
	only.apply({"id": "red", "marker": {"x": 0.5, "y": 0.5, "area": 0.004}}, 0.0, 1.0, 10.0)
	var eff := BodyMetrics.effectors(only)
	_check(eff.keys() == ["marker"], "giocatore fatto solo dal marker: effettore \"marker\"")


## PlayerState con mani e faccia (come dal tracker con "hands" e "face").
static func with_hands_face(open_r: float, pinch_r: float, face: Dictionary) -> PlayerState:
	var p := state({"wrist_r": Vector2(0.6, 0.3)})
	var pkt := {"id": "p1", "hands": {"r": {"wrist": [0.6, 0.3, 1.0], "open": open_r, "pinch": pinch_r}}}
	if not face.is_empty():
		var f := {"x": 0.5, "y": 0.2}
		f.merge(face)
		pkt["face"] = f
	p.apply(pkt, 0.0, 1.0, 10.0)
	return p


func _test_hands_face() -> void:
	print("-- mani e faccia")
	var fist := with_hands_face(0.1, 0.0, {"yaw": 30.0, "pitch": -10.0, "roll": 5.0, "mouth_open": 0.8, "smile": 0.2})
	_check(is_equal_approx(BodyMetrics.hand_open(fist, "r"), 0.1) and is_nan(BodyMetrics.hand_open(fist, "l")),
		"hand_open: valore della mano vista, NAN per quella non vista")
	_check(is_equal_approx(BodyMetrics.face_value(fist, "yaw"), 30.0) and is_nan(BodyMetrics.face_value(state({}), "yaw")),
		"face_value: yaw, NAN senza faccia")
	var g: Node = load(GestureScript).new()
	var cases := [
		[g.Gesture.HAND_CLOSED, 0.9, "pugno chiuso"], [g.Gesture.PINCH, 0.0, "nessun pizzico"],
		[g.Gesture.MOUTH_OPEN, 0.8, "bocca aperta"], [g.Gesture.SMILE, 0.2, "sorriso"],
		[g.Gesture.HEAD_TURN_RIGHT, 1.0, "testa girata a destra (30° ≥ 25°)"], [g.Gesture.HEAD_TURN_LEFT, 0.0, "non a sinistra"],
		[g.Gesture.HEAD_DOWN, 0.4, "testa un po' in giù (10° / 25°)"], [g.Gesture.HEAD_TILT_RIGHT, 0.2, "inclinata a destra"],
	]
	for c: Array in cases:
		g.gesture = c[0]
		_check(absf(g.value_for(fist) - float(c[1])) < 0.01, "gesto: %s (%.2f)" % [c[2], g.value_for(fist)])
	g.gesture = g.Gesture.HAND_CLOSED
	g.side = "l"
	_check(g.value_for(fist) == 0.0, "gesto della mano sinistra: la sinistra non è vista → 0")
	g.side = ""
	_check(g.value_for(state({"wrist_r": Vector2(0.6, 0.3)})) == 0.0, "senza dati delle mani il gesto non scatta")
	g.free()


func _test_tracking_quality() -> void:
	print("-- TrackingQuality")
	var good := state({"shoulder_l": Vector2(0.45, 0.5), "elbow_r": Vector2(0.6, 0.5), "wrist_r": Vector2(0.6, 0.3)})
	var close := state({"shoulder_l": Vector2(0.45, 0.5), "wrist_r": Vector2(0.6, 0.3)})
	var no_hands := state({"shoulder_l": Vector2(0.45, 0.5), "nose": Vector2(0.5, 0.3)})
	var q := TrackingQuality.new()
	q.sample(no_hands, 0.0)
	_check(q.hint() == "", "appena partito: nessun consiglio")
	for i in 120:  # 4 s a 30 Hz: mani visibili solo un frame su due
		q.sample(no_hands if i % 2 == 0 else good, i / 30.0)
	_check(q.hint() == TrackingQuality.HINT_HANDS, "mani spesso perse → consiglio su luce e distanza")
	q = TrackingQuality.new()
	for i in 120:
		q.sample(close, i / 30.0)
	_check(q.hint() == TrackingQuality.HINT_TOO_CLOSE, "mani viste ma mai i gomiti → troppo vicino")
	q.uses_pose = false
	_check(q.hint() == "", "senza scheletro (es. solo contatti) niente consiglio sui gomiti")
	q = TrackingQuality.new()
	for i in 120:
		q.sample(good, i / 30.0)
	_check(q.hint() == "", "mani e gomiti visibili: nessun consiglio")
	q = TrackingQuality.new()
	for i in 120:
		q.sample(null, i / 30.0)
	_check(q.hint() == "", "nessuno davanti alla camera: nessun consiglio")


func _test_baseline() -> void:
	print("-- BodyMetrics.Baseline")
	var b := BodyMetrics.Baseline.new()
	for i in 30:
		b.update(state({"shoulder_l": Vector2(0.45, 0.5), "shoulder_r": Vector2(0.55, 0.5)}), 1.0 / 30.0)
	_check(absf(b.offset) < 0.001, "a riposo offset 0")
	b.update(state({"shoulder_l": Vector2(0.45, 0.4), "shoulder_r": Vector2(0.55, 0.4)}), 1.0 / 30.0)
	_check(b.jump() > 0.5 and b.crouch() == 0.0, "spalle più in alto → jump (%.2f)" % b.jump())
	var b2 := BodyMetrics.Baseline.new()
	b2.update(state({"shoulder_l": Vector2(0.45, 0.5), "shoulder_r": Vector2(0.55, 0.5)}), 1.0 / 30.0)
	b2.update(state({"shoulder_l": Vector2(0.45, 0.65), "shoulder_r": Vector2(0.55, 0.65)}), 1.0 / 30.0)
	_check(b2.crouch() > 0.8, "spalle più in basso → crouch (%.2f)" % b2.crouch())
	for i in 600:  # 20 s accovacciato: il riposo si adatta
		b2.update(state({"shoulder_l": Vector2(0.45, 0.65), "shoulder_r": Vector2(0.55, 0.65)}), 1.0 / 30.0)
	_check(b2.crouch() < 0.01, "il riposo si adatta lentamente alla nuova posizione")


func _feed_for(bi: Node, seconds: float, players: Array) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		bi.ingest_packet({"v": 1, "players": players})
		await process_frame


func _test_gesture(bi: Node) -> void:
	print("-- GestureController")
	var g: Node = load(GestureScript).new()
	g.hold_time = 0.3
	var events: Array[String] = []
	g.activated.connect(func(id: StringName) -> void: events.append("on:" + id))
	g.deactivated.connect(func(id: StringName) -> void: events.append("off:" + id))
	root.add_child(g)
	await _feed_for(bi, 0.3, [body(Vector2(0.6, 0.7))])
	_check(not g.is_active() and not Input.is_action_pressed(&"game_start"), "braccia giù: niente gesto")
	await _feed_for(bi, 0.15, [body(Vector2(0.6, 0.1))])
	_check(not g.is_active(), "braccio alzato per meno di hold_time: niente")
	await _feed_for(bi, 0.1, [body(Vector2(0.6, 0.7))])
	await _feed_for(bi, 0.6, [body(Vector2(0.6, 0.1))])
	_check(g.is_active(&"p1") and Input.is_action_pressed(&"game_start"), "braccio alzato a lungo: azione game_start premuta")
	await _feed_for(bi, 0.3, [body(Vector2(0.6, 0.42))])  # appena sopra la spalla: isteresi, resta attivo
	_check(g.is_active(), "isteresi: sotto la soglia di attivazione ma sopra quella di rilascio")
	await _feed_for(bi, 0.3, [body(Vector2(0.6, 0.7))])
	_check(not g.is_active() and not Input.is_action_pressed(&"game_start"), "braccio giù: azione rilasciata")
	_check(events == ["on:p1", "off:p1"], "segnali activated/deactivated (%s)" % str(events))
	await _feed_for(bi, 0.5, [body(Vector2(0.6, 0.1))])
	_check(g.is_active(), "di nuovo attivo")
	for i in 30:  # il giocatore sparisce
		await process_frame
	await create_timer(0.4).timeout
	_check(not g.is_active() and not Input.is_action_pressed(&"game_start"), "giocatore perso: azione rilasciata")
	g.queue_free()


func _test_colliders(bi: Node) -> void:
	print("-- BodyColliders")
	var bc: Node2D = load(CollidersScript).new()
	bc.forearms = true
	root.add_child(bc)
	await _feed_for(bi, 0.3, [body(Vector2(0.7, 0.3))])
	var vp: Vector2 = root.get_visible_rect().size
	var hand: Area2D = bc.get_part(&"p1", "hand_r")
	_check(hand != null and hand.get_meta(&"player_id") == &"p1", "area sulla mano destra di p1")
	var expected: Vector2 = load("res://core/body/body_metrics.gd").hand_center(bi.get_player(&"p1"), "r")
	_check(hand != null and hand.global_position.distance_to(expected) < vp.y * 0.01, "area nel centro della mano")
	_check(hand != null and hand.collision_layer == BODY_LAYER, "sul layer body")
	_check(bc.get_part(&"p1", "forearm_r") != null and bc.get_part(&"p1", "forearm_l") == null, "avambraccio destro (c'è il gomito), sinistro no")

	# Un'area di prova sul layer body deve sentire la mano.
	var probe := Area2D.new()
	probe.collision_layer = 0
	probe.collision_mask = BODY_LAYER
	var cs := CollisionShape2D.new()
	var shape := CircleShape2D.new()
	shape.radius = vp.y * 0.02
	cs.shape = shape
	probe.add_child(cs)
	probe.position = Vector2(0.7, 0.3) * vp
	var hits: Array[StringName] = []
	probe.area_entered.connect(func(a: Area2D) -> void: hits.append(a.get_meta(&"player_id", &"")))
	root.add_child(probe)
	await _feed_for(bi, 0.2, [body(Vector2(0.7, 0.3))])
	_check(hits.has(&"p1"), "collisione mano → area di gioco")

	bc.play_part = "hand_r"
	bi.ingest_packet({"v": 1, "caps": ["pose", "markers", "effectors"], "players": []})
	await _feed_for(bi, 0.2, [body(Vector2(0.7, 0.3)), {"id": "red", "marker": {"x": 0.2, "y": 0.2, "area": 0.004}}])
	_check(bc.get_part(&"p1", "hand_r") != null and bc.get_part(&"p1", "hand_l") == null,
		"gioco a una mano: p1 tocca solo con la destra")
	_check(bc.get_part(&"red", "marker") != null, "gioco a una mano: il giocatore fatto solo dal marker tocca comunque")
	bc.play_part = ""

	# Una mano sola alla volta: comanda la prima, le altre no; se sparisce, passa a un'altra.
	bc.single_effector = true
	var two_hands := [
		{"id": "p1", "effectors": {"e0": [0.3, 0.5, 1.0]}},
		{"id": "p2", "effectors": {"e0": [0.7, 0.5, 1.0]}},
	]
	await _feed_for(bi, 0.2, [two_hands[0]])
	await _feed_for(bi, 0.2, two_hands)
	_check(bc.get_parts().size() == 1 and bc.get_part(&"p1", "e0") != null, "una mano sola: comanda quella arrivata prima")
	await _feed_for(bi, 0.5, [two_hands[1]])
	_check(bc.get_parts().size() == 1 and bc.get_part(&"p2", "e0") != null, "la prima esce: comanda l'altra")

	# Mano persa per un attimo (sul tavolo succede): il cursore resta e tocca, poi solo disegnato.
	var cursor: Area2D = bc.get_part(&"p2", "e0")
	await create_timer(0.6).timeout  # niente dati: p2 si perde dopo 0,3 s, il cursore resta
	await physics_frame
	_check(bc.get_parts().size() == 1 and bc.get_parts()[0] == cursor and not bc.ghost_visible(),
		"mano persa da poco: il cursore resta dov'era e tocca ancora")
	await create_timer(0.7).timeout
	await physics_frame
	_check(bc.get_parts().is_empty() and bc.ghost_visible(), "persa da più di cursor_hold_time: non tocca, resta disegnato")

	# Torna con un altro id durante la tenuta: stesso cursore, l'attesa sul bersaglio continua.
	var dwell: Area2D = load("res://core/controllers/dwell_target.gd").new()
	dwell.dwell_time = 0.6
	dwell.decay = 4.0
	dwell.set_box_size(Vector2(vp.y * 0.2, vp.y * 0.2))
	dwell.position = Vector2(0.5, 0.5) * vp
	var fired: Array[bool] = [false]
	dwell.selected.connect(func() -> void: fired[0] = true)
	root.add_child(dwell)
	await _feed_for(bi, 0.15, [{"id": "p3", "effectors": {"e0": [0.5, 0.5, 1.0]}}])
	var same: Area2D = bc.get_part(&"p3", "e0")
	await create_timer(0.7).timeout  # mano persa: p3 scade dopo 0,3 s, poi il cursore è tenuto
	await physics_frame
	var kept: float = dwell.progress
	_check(not fired[0] and kept > 0.2 and kept < 0.95, "mano persa: l'attesa resta a metà (%.2f), non scatta da sola" % kept)
	await _feed_for(bi, 0.3, [{"id": "p4", "effectors": {"e0": [0.5, 0.5, 1.0]}}])
	_check(bc.get_part(&"p4", "e0") == same and bc.get_parts().size() == 1, "torna con un altro id: è lo stesso cursore")
	_check(fired[0], "l'attesa riprende da dove era: selezionato")
	dwell.queue_free()
	bc.single_effector = false

	await create_timer(0.5).timeout  # nessun dato: il giocatore si perde
	await physics_frame
	await physics_frame
	_check(bc.get_parts().is_empty(), "giocatore perso: aree rimosse")
	probe.queue_free()
	bc.queue_free()


func _test_dwell_target(bi: Node) -> void:
	print("-- DwellTarget")
	var vp: Vector2 = root.get_visible_rect().size
	var bc: Node2D = load(CollidersScript).new()
	root.add_child(bc)
	var t: Area2D = load("res://core/controllers/dwell_target.gd").new()
	t.size = vp * 0.3
	t.position = vp * 0.5
	t.dwell_time = 0.25
	var who: Array = []
	t.selected_by.connect(func(pid: StringName, part: String) -> void: who.append([pid, part]))
	root.add_child(t)
	var on_target := [{"id": "p1", "effectors": {"e0": [0.5, 0.5, 1.0]}}, {"id": "p2", "effectors": {"e0": [0.9, 0.9, 1.0]}}]
	t.accept_players = PackedStringArray(["p2"])
	await _feed_for(bi, 0.5, on_target)
	_check(who.is_empty() and t.progress == 0.0, "filtro giocatori: p1 sopra, ma si accetta solo p2")
	t.accept_players = PackedStringArray()
	t.accept_parts = PackedStringArray(["hand_r"])
	await _feed_for(bi, 0.5, on_target)
	_check(who.is_empty(), "filtro parti: e0 non è hand_r")
	t.accept_parts = PackedStringArray()
	t.enabled = false
	await _feed_for(bi, 0.5, on_target)
	_check(who.is_empty() and t.progress == 0.0, "disattivato: non reagisce")
	t.enabled = true
	await _feed_for(bi, 0.5, on_target)
	_check(who.size() == 1 and who[0] == [&"p1", "e0"], "attivo e senza filtri: selected_by(p1, e0) una volta sola (%s)" % str(who))
	var away := [{"id": "p1", "effectors": {"e0": [0.05, 0.05, 1.0]}}]
	await _feed_for(bi, 0.05, away)
	_check(t.progress == 0.0, "mano uscita dopo lo scatto: l'attesa riparte da zero")
	await _feed_for(bi, 0.15, on_target)
	_check(who.size() == 1, "tornata da poco: non scatta subito")
	await _feed_for(bi, 0.3, on_target)
	_check(who.size() == 2, "tolta e rimessa per tutta l'attesa: scatta di nuovo")
	t.queue_free()
	# Due bersagli che la stessa mano tocca entrambi: senza gruppo scattano tutti e due,
	# con un gruppo esclusivo solo il più vicino al centro della mano.
	var script: GDScript = load("res://core/controllers/dwell_target.gd")
	for group: StringName in [&"", &"griglia"]:
		var fired: Array[String] = []
		var pair: Array[Area2D] = []
		for k in 2:
			var d: Area2D = script.new()
			d.size = vp * 0.3
			d.position = vp * Vector2(0.4 + 0.25 * k, 0.5)  # si sovrappongono al centro
			d.dwell_time = 0.25
			d.exclusive_group = group
			d.selected.connect(func() -> void: fired.append("AB"[k]))
			root.add_child(d)
			pair.append(d)
		await _feed_for(bi, 0.6, [{"id": "p1", "effectors": {"e0": [0.5, 0.5, 1.0]}}])  # più vicina ad A
		if group == &"":
			_check(fired.size() == 2, "senza gruppo: la mano su due bersagli li attiva entrambi (%s)" % str(fired))
		else:
			_check(fired == ["A"], "gruppo esclusivo: solo il più vicino (%s)" % str(fired))
		for d in pair:
			d.queue_free()
		await process_frame
	bc.queue_free()
