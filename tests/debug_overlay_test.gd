extends SceneTree
## PacketStats e pannello di debug (autoload DebugOverlay, azione toggle_debug_overlay).

var _fail: int = 0


func _check(cond: bool, msg: String) -> void:
	print(("  ok    " if cond else "  FAIL  ") + msg)
	if not cond:
		_fail += 1


func _initialize() -> void:
	await process_frame
	_test_stats()
	await _test_overlay()
	quit(1 if _fail > 0 else 0)


func _test_stats() -> void:
	print("-- PacketStats")
	var s := PacketStats.new()
	_check(s.rate() == 0.0 and is_inf(s.age(0.0)) and is_nan(s.jitter()), "vuoto: niente frequenza, età infinita")
	for i in 90:  # 3 s a 30 pacchetti/s, consegna regolare 50 ms dopo lo scatto
		var t := 100.0 + i / 30.0
		s.add(t + 0.05, t)
	_check(absf(s.rate() - 30.0) < 0.5, "30 pacchetti/s (%.2f)" % s.rate())
	_check(s.jitter() < 0.001, "consegna regolare: irregolarità ~0 (%.4f s)" % s.jitter())
	_check(absf(s.age(100.0 + 89 / 30.0 + 0.05 + 0.2) - 0.2) < 0.001, "età dell'ultimo pacchetto")
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	s.reset()
	for i in 90:  # ritardo che varia tra 0 e 30 ms
		var t := 200.0 + i / 30.0
		s.add(t + 0.05 + rng.randf_range(0.0, 0.03), t)
	_check(s.jitter() > 0.02 and s.jitter() <= 0.031, "consegna irregolare 0–30 ms: +%d ms al 90%%" % roundi(s.jitter() * 1000.0))
	var no_t := PacketStats.new()
	for i in 10:
		no_t.add(i / 30.0)
	_check(is_nan(no_t.jitter()) and no_t.rate() > 29.0, "pacchetti senza istante di scatto: frequenza sì, irregolarità no")


func _test_overlay() -> void:
	print("-- DebugOverlay")
	var bi: Node = root.get_node("BodyInput")
	bi.simulator_fallback = false
	var ov: CanvasLayer = root.get_node("DebugOverlay")
	_check(not ov.visible, "chiuso all'avvio")
	_check(InputMap.has_action(&"toggle_debug_overlay"), "azione toggle_debug_overlay nell'Input Map")
	var ev := InputEventAction.new()
	ev.action = &"toggle_debug_overlay"
	ev.pressed = true
	Input.parse_input_event(ev)
	await process_frame
	await process_frame
	_check(ov.visible, "l'azione lo apre")

	var t0: float = bi.now()
	for i in 20:
		bi.ingest_packet({"v": 1, "t": 500.0 + i / 30.0, "fps": 30.0, "caps": ["pose"], "players": [{"id": "p1", "pose": {
			"shoulder_l": [0.45, 0.5, 1.0], "shoulder_r": [0.55, 0.5, 1.0],
			"elbow_r": [0.6, 0.45, 1.0], "wrist_r": [0.62, 0.3, 1.0]},
			"hands": {"r": {"wrist": [0.62, 0.3, 1.0], "open": 0.9, "pinch": 0.1}},
			"face": {"x": 0.5, "y": 0.3, "yaw": 12.0, "pitch": -3.0, "roll": 2.0, "mouth_open": 0.4, "smile": 0.1}}]},
			t0 + i / 30.0)
	await process_frame
	await process_frame  # disegno del pannello senza errori
	var text := ""
	for row: Array in ov.lines():
		text += String(row[0]) + "\n"
	_check(text.contains("pacchetti/s") and text.contains("30.0 fps"), "frequenza del sensore e pacchetti/s")
	_check(text.contains("p1:") and text.contains("mano destra sì") and text.contains("hand_r"), "giocatore, mano destra ed effettore")
	_check(text.contains("Capacità: pose"), "capacità")
	_check(text.contains("destra aperta 0.9") and text.contains("girata +12°"), "mano aperta e testa girata")
	_check(text.contains("Ritardo stimato") and text.contains("Filtro"), "ritardo stimato e filtro")
	_check(ov.get_node("Skeleton").get_script().resource_path.ends_with("body_debug_draw.gd"), "disegna gli scheletri")

	Input.parse_input_event(ev)
	await process_frame
	await process_frame
	_check(not ov.visible, "l'azione lo richiude")
	bi.update_timeouts(bi.now() + 10.0)
