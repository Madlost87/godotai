extends CanvasLayer
## Autoload "DebugOverlay": pannello di debug sopra qualsiasi scena (menu, giochi,
## strumenti), uguale per tutti (docs/SPEC.md §6.2). Si apre e si chiude con l'azione
## toggle_debug_overlay (F3). Mostra:
## - scheletri di tutti i giocatori (BodyDebugDraw) ed effettori, cioè i punti che
##   toccano gli oggetti dei giochi;
## - sorgente, fps del sensore, pacchetti/s, età dell'ultimo, irregolarità degli arrivi
##   (PacketStats), fps di Godot, ritardo stimato, filtro, capacità, sessione;
## - per ogni giocatore: mani viste, effettori, mano aperta/pizzico e testa (se ci sono); negli ultimi secondi quanto spesso si
##   vedono mani e gomiti, con un consiglio se il sensore vede male (TrackingQuality).
## Le statistiche si raccolgono anche a pannello chiuso: quando lo apri sono già pronte.

const ACTION := &"toggle_debug_overlay"
const PANEL_BG := Color(0.0, 0.0, 0.0, 0.62)
const TEXT := Color(0.92, 0.95, 1.0)
const DIM := Color(0.65, 0.7, 0.78)
const WARN := Color(1.0, 0.65, 0.35)
## Oltre questa irregolarità degli arrivi il cursore rischia di muoversi a scatti.
const JITTER_WARN := 0.02
## Senza pacchetti da più di così: avviso.
const AGE_WARN := 0.5

var stats := PacketStats.new()
var quality := TrackingQuality.new()

var _skeleton: BodyDebugDraw
var _canvas: Node2D


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_skeleton = BodyDebugDraw.new()
	_skeleton.name = "Skeleton"
	add_child(_skeleton)
	_canvas = Node2D.new()
	_canvas.name = "Panel"
	_canvas.draw.connect(_draw_panel)
	add_child(_canvas)
	BodyInput.packet_received.connect(_on_packet)
	BodyInput.source_changed.connect(func(_s: String) -> void: stats.reset())


func toggle() -> void:
	visible = not visible


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(ACTION):
		toggle()
		get_viewport().set_input_as_handled()


func _on_packet(packet: Dictionary) -> void:
	var t: Variant = packet.get("t")
	stats.add(BodyInput.last_packet_time, float(t) if (t is float or t is int) else NAN)


func _process(_delta: float) -> void:
	if _canvas == null:
		return
	var players := _sorted_players()
	quality.uses_pose = BodyInput.has_capability("pose")
	quality.sample(players[0] if not players.is_empty() else null, BodyInput.now())
	if visible:
		_skeleton.line_width = maxf(_canvas.get_viewport_rect().size.y * 0.005, 1.0)
		_canvas.queue_redraw()


func _sorted_players() -> Array[PlayerState]:
	var players := BodyInput.get_players()
	players.sort_custom(func(a: PlayerState, b: PlayerState) -> bool: return String(a.id) < String(b.id))
	return players


## Righe del pannello: [testo, colore]. Separato dal disegno per poterlo testare.
func lines() -> Array:
	var out: Array = []
	var now: float = BodyInput.now()
	var src: String = BodyInput.source_name()
	out.append(["DEBUG  ·  F3 chiude", DIM])
	out.append(["Sorgente: %s%s" % [src, "  ·  REC" if BodyInput.is_recording() else ""], TEXT])
	var age := stats.age(now)
	if src != "SIMULATOR":
		out.append(["Sensore: %.1f fps  ·  arrivano %.1f pacchetti/s" % [BodyInput.tracker_fps, stats.rate()], TEXT])
		if age > AGE_WARN:
			out.append(["Nessun pacchetto da %s" % ("sempre" if is_inf(age) else "%.1f s" % age), WARN])
		var j := stats.jitter()
		if not is_nan(j):
			out.append(["Arrivi irregolari: +%d ms (90%%)" % roundi(j * 1000.0), WARN if j > JITTER_WARN else TEXT])
	var vp := _canvas.get_viewport_rect().size if _canvas != null else Vector2.ZERO
	out.append(["Godot: %d fps  ·  schermo %d×%d" % [Engine.get_frames_per_second(), vp.x, vp.y], TEXT])
	out.append(["Ritardo stimato movimento → gioco: ~%d ms" % roundi(BodyInput.input_latency * 1000.0), TEXT])
	out.append(["Filtro: min_cutoff %.1f  ·  beta %.1f  ·  fluidità %s" % [
		BodyInput.filter_min_cutoff, BodyInput.filter_beta, "sì" if BodyInput.display_smoothing else "no"], DIM])
	var caps := ", ".join(BodyInput.capabilities) if not BodyInput.capabilities.is_empty() else "nessuna"
	var session: Dictionary = BodyInput.get_session()
	var sess := "nessuna" if session.is_empty() else "%s, max %s giocatori" % [
		str(session.get("game", "?")), str(session.get("max_players", "?"))]
	out.append(["Capacità: %s  ·  sessione: %s" % [caps, sess], DIM])
	var players := _sorted_players()
	if players.is_empty():
		out.append(["Nessun giocatore", WARN])
	for p in players:
		var eff := BodyMetrics.effectors(p).keys()
		out.append(["%s: %d punti  ·  mano destra %s, sinistra %s  ·  effettori: %s" % [
			p.id, p.point_names().size(),
			"sì" if BodyMetrics.has_hand(p, "r") else "no", "sì" if BodyMetrics.has_hand(p, "l") else "no",
			", ".join(eff) if not eff.is_empty() else "nessuno"], BodyDebugDraw.color_for(p.id)])
		var hands: PackedStringArray = []
		for side in ["l", "r"]:
			var o := BodyMetrics.hand_open(p, side)
			if not is_nan(o):
				hands.append("%s aperta %.1f, pizzico %.1f" % [
					"destra" if side == "r" else "sinistra", o, BodyMetrics.hand_pinch(p, side)])
		if not hands.is_empty():
			out.append(["    mani: " + "  ·  ".join(hands), DIM])
		var yaw := BodyMetrics.face_value(p, "yaw")
		if not is_nan(yaw):
			out.append(["    testa: girata %+d°, su %+d°, inclinata %+d°  ·  bocca %.1f, sorriso %.1f" % [
				roundi(yaw), roundi(BodyMetrics.face_value(p, "pitch")), roundi(BodyMetrics.face_value(p, "roll")),
				BodyMetrics.face_value(p, "mouth_open"), BodyMetrics.face_value(p, "smile")], DIM])
	var q := quality.stats()
	if q["person"] > 0.0:
		var seen := "Ultimi %d s: persona %d%%  ·  mani %d%%" % [roundi(quality.window), roundi(q["person"] * 100.0), roundi(q["hands"] * 100.0)]
		if quality.uses_pose:
			seen += "  ·  gomiti %d%%" % roundi(q["elbows"] * 100.0)
		out.append([seen, TEXT])
	var hint := quality.hint()
	if hint != "":
		out.append([hint, WARN])
	return out


func _draw_panel() -> void:
	var vp := _canvas.get_viewport_rect().size
	var font := ThemeDB.fallback_font
	# effettori: anelli con il nome, i punti che toccano davvero gli oggetti dei giochi
	var r := vp.y * 0.03
	var efs := maxi(int(vp.y * 0.02), 8)
	for p in _sorted_players():
		var c := BodyDebugDraw.color_for(p.id)
		var eff := BodyMetrics.effectors(p)
		for n: String in eff:
			var pos: Vector2 = eff[n]
			_canvas.draw_arc(pos, r, 0.0, TAU, 32, c, maxf(vp.y * 0.004, 1.0), true)
			_canvas.draw_string(font, pos + Vector2(r * 1.1, -r * 0.6), n, HORIZONTAL_ALIGNMENT_LEFT, -1, efs, c)
	# pannello di testo in alto a sinistra
	var fs := maxi(int(vp.y * 0.024), 8)
	var lh := fs * 1.35
	var pad := fs * 0.6
	var rows := lines()
	var w := 0.0
	for row: Array in rows:
		w = maxf(w, font.get_string_size(row[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var origin := Vector2(vp.y * 0.02, vp.y * 0.02)
	_canvas.draw_rect(Rect2(origin, Vector2(minf(w + pad * 2.0, vp.x - origin.x * 2.0), lh * rows.size() + pad * 2.0)), PANEL_BG)
	for i in rows.size():
		_canvas.draw_string(font, origin + Vector2(pad, pad + lh * i + fs), rows[i][0],
			HORIZONTAL_ALIGNMENT_LEFT, vp.x - origin.x * 2.0 - pad * 2.0, fs, rows[i][1])
