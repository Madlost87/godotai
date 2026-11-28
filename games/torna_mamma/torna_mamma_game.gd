extends BodyGame
## Torna dalla mamma — primo gioco di coding per bambine e bambini dai 4 ai 7 anni.
##
## Il riccetto deve raggiungere la mamma dall'altra parte del prato. Le bambine mettono
## nello zaino una fila di simboli (il programma): cibi con la freccia (un passo in quella
## direzione) e carezze (coraggio: salta ruscelli e sassi). Con "Vai!" il riccetto usa i
## simboli uno alla volta; quello in uso si illumina. Se si ferma, il simbolo dove si è
## bloccato lampeggia (debug) e si riprova, senza punizioni.
##
## Una mano sola alla volta (BodyColliders.single_effector; con lo scheletro la destra):
## si gioca a turno, senza mani che si sovrappongono.
## Comandi (tutti con la mano ferma, funzionano con webcam, tavolo o pavimento proiettato):
## - simbolo della cesta → va nella prima casella libera dello zaino;
## - simbolo nello zaino → torna nella cesta;
## - pulsante "Vai!" (o game_start, Invio; con lo scheletro anche le due braccia alzate).
## Tastiera: ui_left/ui_right scelgono il simbolo, ui_down lo mette nello zaino,
## program_undo toglie l'ultimo.
##
## Due percorsi di livelli (levels.json): "piccola" (4–5 anni) e "grande" (6–7), ognuno con
## i suoi progressi. Pannello F2: chi gioca (a turno, solo piccola, solo grande), livello,
## svuota zaino. A turno: quando una arriva dalla mamma tocca all'altra.

const Runner := preload("res://games/torna_mamma/program_runner.gd")
const LEVELS_PATH := "res://games/torna_mamma/levels.json"
const TRACKS := ["piccola", "grande"]
const MODES := ["turni", "piccola", "grande"]
const MODE_NAMES := {"turni": "a turno", "piccola": "solo la piccola", "grande": "solo la grande"}
const SETTINGS := "torna_mamma"

enum State { EDIT, RUNNING, WIN, FAIL }

# Colori tenui (niente rosso, blu o giallo saturi: sono i colori dei marker).
const BG := Color(0.13, 0.17, 0.16)
const GRASS := Color(0.42, 0.62, 0.38)
const GRASS_2 := Color(0.38, 0.58, 0.35)
const BUSH := Color(0.2, 0.4, 0.24)
const WATER := Color(0.42, 0.72, 0.78)
const ROCK := Color(0.6, 0.6, 0.58)
const FLOWER := Color(0.92, 0.6, 0.8)
const HEDGEHOG := Color(0.55, 0.38, 0.26)
const HEDGEHOG_FACE := Color(0.88, 0.74, 0.58)
const PANEL := Color(0.2, 0.24, 0.26)
const SLOT := Color(0.28, 0.33, 0.35)
const ACTIVE := Color(0.98, 0.92, 0.7)
const WARN := Color(1.0, 0.62, 0.35)
const TEXT := Color(0.95, 0.97, 1.0)
const GO := Color(0.45, 0.78, 0.5)
const TRACK_COLORS := {"piccola": Color(0.75, 0.55, 0.92), "grande": Color(0.45, 0.85, 0.65)}

## Secondi per ogni simbolo eseguito.
@export var step_time: float = 0.7
## Secondi di festa con la mamma prima del livello dopo.
@export var win_time: float = 3.0
## Secondi in cui il riccetto resta fermo dove si è bloccato.
@export var fail_time: float = 1.6
@export var dwell_time: float = 1.0

var runner := Runner.new()
var levels: Dictionary = {}  # traccia → Array di livelli
var mode: String = "turni"
var progress: Dictionary = {"piccola": 0, "grande": 0}  # livello a cui è arrivata ciascuna
var track: String = "piccola"
var level: Dictionary = {}
var program: Array[String] = []
var state: State = State.EDIT
var result: Dictionary = {}
var step_index: int = -1  # simbolo in esecuzione (indice nello zaino)
var fail_slot: int = -1
var flowers: int = 0
var cursor: int = 0  # simbolo della cesta scelto con la tastiera
var load_error: String = ""

var _timer: float = 0.0
var _k: int = 0  # prossimo passo da animare
var _picked: Dictionary = {}  # fiori raccolti in questa corsa (Vector2i → true)
var _cub_from := Vector2.ZERO  # in caselle
var _cub_to := Vector2.ZERO
var _cub_jump := false
var _facing := Vector2i(1, 0)
var _blink: float = 0.0
var _basket: Array[DwellTarget] = []
var _slots: Array[DwellTarget] = []
var _go: DwellTarget


func _game_ready() -> void:
	load_error = _load_levels()
	mode = str(AppSettings.get_value(SETTINGS, "mode", "turni"))
	if not MODES.has(mode):
		mode = "turni"
	for t in TRACKS:
		progress[t] = clampi(int(AppSettings.get_value(SETTINGS, "level_" + t, 0)), 0, maxi(levels.get(t, []).size() - 1, 0))
	track = "grande" if mode == "grande" else "piccola"
	_go = _make_target(&"go")
	_go.selected.connect(start_run)
	# Con lo scheletro (camera davanti) anche "evviva!", le due braccia alzate, vuol dire Vai.
	var cheer := GestureController.new()
	cheer.gesture = GestureController.Gesture.BOTH_ARMS_RAISED
	cheer.action = &"game_start"
	cheer.hold_time = 0.5
	add_child(cheer)
	get_viewport().size_changed.connect(_layout)
	_add_panel_items()
	if load_error == "":
		load_level(track, int(progress[track]))


func _load_levels() -> String:
	var text := FileAccess.get_file_as_string(LEVELS_PATH)
	var data: Variant = JSON.parse_string(text)
	if not (data is Dictionary) or not (data.get("tracks") is Dictionary):
		return "levels.json non valido"
	for t in TRACKS:
		var list: Variant = data["tracks"].get(t)
		if not (list is Array) or list.is_empty():
			return "levels.json: manca il percorso '%s'" % t
		levels[t] = list
	return ""


# --- Livelli e turni ---------------------------------------------------------------------

func load_level(t: String, index: int) -> void:
	track = t
	var list: Array = levels[t]
	index = posmod(index, list.size())
	progress[t] = index
	level = list[index]
	var err := runner.load_map(level["map"])
	if err != "":
		load_error = "livello %s %d: %s" % [t, index + 1, err]
		return
	program.clear()
	for s: Variant in level.get("preset", []):
		program.append(str(s))
	state = State.EDIT
	fail_slot = -1
	step_index = -1
	flowers = 0
	cursor = 0
	_facing = Vector2i(1, 0)
	_cub_from = Vector2(runner.start)
	_cub_to = _cub_from
	_rebuild_targets()


func symbols() -> Array:
	return level.get("symbols", [])


func slot_count() -> int:
	return int(level.get("slots", 6))


## Livello finito: il prossimo di questa giocatrice e, a turno, tocca all'altra.
func next_level() -> void:
	progress[track] = int(progress[track]) + 1
	if int(progress[track]) >= levels[track].size():
		progress[track] = 0  # finiti tutti: si ricomincia (i primi sono facili e piacciono)
	AppSettings.set_value(SETTINGS, "level_" + track, int(progress[track]))
	var next_track := track
	if mode == "turni":
		next_track = "grande" if track == "piccola" else "piccola"
	load_level(next_track, int(progress[next_track]))


func set_mode(m: String) -> void:
	if not MODES.has(m):
		return
	mode = m
	AppSettings.set_value(SETTINGS, "mode", m)
	if m != "turni" and track != m:
		load_level(m, int(progress[m]))


# --- Zaino -------------------------------------------------------------------------------

func add_symbol(sym: String) -> bool:
	if state != State.EDIT or program.size() >= slot_count() or not symbols().has(sym):
		return false
	program.append(sym)
	fail_slot = -1
	_update_targets()
	return true


func remove_symbol(i: int) -> void:
	if state != State.EDIT or i < 0 or i >= program.size():
		return
	program.remove_at(i)
	fail_slot = -1
	_update_targets()


func clear_program() -> void:
	if state == State.EDIT:
		program.clear()
		fail_slot = -1
		_update_targets()


## "Vai!": il riccetto parte dalla casella di partenza e usa lo zaino.
func start_run() -> void:
	if state != State.EDIT or program.is_empty():
		return
	result = runner.run(program)
	state = State.RUNNING
	step_index = -1
	_k = 0
	_picked.clear()
	fail_slot = -1
	flowers = 0
	_facing = Vector2i(1, 0)
	_cub_from = Vector2(runner.start)
	_cub_to = _cub_from
	_timer = step_time * 0.5  # un attimo di attesa prima del primo passo
	_update_targets()


func _advance(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	var steps: Array = result["steps"]
	if _k < steps.size():
		var s: Dictionary = steps[_k]
		_k += 1
		step_index = int(s["index"])
		_facing = s["facing"]
		_cub_from = Vector2(s["from"])
		_cub_to = Vector2(s["to"])
		_cub_jump = s["kind"] == "jump"
		if s["kind"] == "bump":
			_blink = 0.0
		if runner.cell(s["to"]) == "*" and not _picked.has(s["to"]):
			_picked[s["to"]] = true
			flowers += 1
		_timer = step_time
		return
	_cub_from = _cub_to
	if result["ok"]:
		state = State.WIN
		_timer = win_time
	else:
		state = State.FAIL
		fail_slot = int(result["fail_step"])
		_timer = fail_time
		_blink = 0.0


func _process(delta: float) -> void:
	_blink += delta
	match state:
		State.RUNNING:
			_advance(delta)
		State.WIN:
			_timer -= delta
			if _timer <= 0.0:
				next_level()
		State.FAIL:
			_timer -= delta
			if _timer <= 0.0:
				state = State.EDIT  # si riprova: lo zaino resta, il simbolo sbagliato lampeggia
				_cub_from = Vector2(runner.start)
				_cub_to = _cub_from
				_facing = Vector2i(1, 0)
				step_index = -1
				_update_targets()
	if Input.is_action_just_pressed(&"game_start"):
		start_run()
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if symbols().is_empty():
		return
	if event.is_action_pressed(&"ui_right"):
		cursor = (cursor + 1) % symbols().size()
	elif event.is_action_pressed(&"ui_left"):
		cursor = (cursor - 1 + symbols().size()) % symbols().size()
	elif event.is_action_pressed(&"ui_down"):
		add_symbol(str(symbols()[cursor]))
	elif event.is_action_pressed(&"program_undo"):
		remove_symbol(program.size() - 1)
	else:
		return
	get_viewport().set_input_as_handled()


# --- Bersagli a sosta (cesta, zaino, Vai) ------------------------------------------------

func _make_target(id: StringName) -> DwellTarget:
	var t := DwellTarget.new()
	t.name = String(id)
	t.dwell_time = dwell_time
	t.exclusive_group = &"torna_mamma"
	t.ring_color = ACTIVE
	add_child(t)
	return t


func _rebuild_targets() -> void:
	for t in _basket + _slots:
		t.queue_free()
	_basket.clear()
	_slots.clear()
	for i in symbols().size():
		var t := _make_target(StringName("basket_%d" % i))
		var sym := str(symbols()[i])
		t.selected.connect(func() -> void:
			add_symbol(sym)
			t.reset())  # tenendo la mano lì se ne aggiunge un altro dopo dwell_time
		_basket.append(t)
	for i in slot_count():
		var t := _make_target(StringName("slot_%d" % i))
		t.selected.connect(func() -> void:
			remove_symbol(i)
			t.reset())
		_slots.append(t)
	_layout()
	_update_targets()


func _update_targets() -> void:
	var editing := state == State.EDIT
	for t in _basket:
		t.enabled = editing and program.size() < slot_count()
	for i in _slots.size():
		_slots[i].enabled = editing and i < program.size()
	if _go != null:
		_go.enabled = editing and not program.is_empty()


func _layout() -> void:
	for i in _basket.size():
		var r := basket_rect(i)
		_basket[i].position = r.get_center()
		_basket[i].set_box_size(r.size)
	for i in _slots.size():
		var r := slot_rect(i)
		_slots[i].position = r.get_center()
		_slots[i].set_box_size(r.size)
	if _go != null:
		var r := go_rect()
		_go.position = r.get_center()
		_go.set_box_size(r.size)


## Rettangoli in pixel (proporzionali allo schermo). Tutto ciò che si tocca sta nella metà
## bassa: davanti a un muro proiettato i bambini ci arrivano.
func field_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var area := Rect2(vp.x * 0.04, vp.y * 0.1, vp.x * 0.92, vp.y * 0.48)
	var cell := minf(area.size.x / maxi(runner.size.x, 1), area.size.y / maxi(runner.size.y, 1))
	var size := Vector2(runner.size) * cell
	return Rect2(area.position + (area.size - size) / 2.0, size)


func cell_size() -> float:
	return field_rect().size.x / maxi(runner.size.x, 1)


func basket_rect(i: int) -> Rect2:
	var vp := get_viewport_rect().size
	var n := maxi(symbols().size(), 1)
	var s := minf(vp.y * 0.16, vp.x * 0.8 / n)
	var gap := s * 0.25
	var total := n * s + (n - 1) * gap
	return Rect2(Vector2((vp.x - total) / 2.0 + i * (s + gap), vp.y * 0.615), Vector2(s, s))


func slot_rect(i: int) -> Rect2:
	var vp := get_viewport_rect().size
	var n := maxi(slot_count(), 1)
	var go_w := vp.y * 0.17
	var avail := vp.x * 0.92 - go_w - vp.y * 0.03
	var s := minf(vp.y * 0.15, avail / n * 0.88)
	var gap := s * 0.12
	var total := n * s + (n - 1) * gap + vp.y * 0.03 + go_w
	return Rect2(Vector2((vp.x - total) / 2.0 + i * (s + gap), vp.y * 0.82), Vector2(s, s))


func go_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var last := slot_rect(maxi(slot_count() - 1, 0))
	var s := vp.y * 0.17
	return Rect2(Vector2(last.end.x + vp.y * 0.03, last.get_center().y - s / 2.0), Vector2(s, s))


# --- Pannello delle azioni (F2) ----------------------------------------------------------

func _add_panel_items() -> void:
	ActionPanel.add_item(&"tm_mode", "Chi gioca", func() -> String: return MODE_NAMES[mode],
		func(d: int) -> void: set_mode(MODES[posmod(MODES.find(mode) + d, MODES.size())]), Callable(), self)
	ActionPanel.add_item(&"tm_level", "Livello", func() -> String:
			return "%s: %d di %d" % [track, int(progress[track]) + 1, levels.get(track, []).size()],
		func(d: int) -> void: load_level(track, int(progress[track]) + d), Callable(), self)
	ActionPanel.add_item(&"tm_clear", "Svuota lo zaino", Callable(), Callable(), clear_program, self)


# --- Disegno -----------------------------------------------------------------------------

func _cell_center(p: Vector2) -> Vector2:
	var f := field_rect()
	var c := cell_size()
	return f.position + (p + Vector2(0.5, 0.5)) * c


func _draw() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), BG)
	var font := ThemeDB.fallback_font
	if load_error != "":
		draw_string(font, Vector2(0, vp.y * 0.5), load_error, HORIZONTAL_ALIGNMENT_CENTER, vp.x, maxi(int(vp.y * 0.04), 8), WARN)
		return
	_draw_banner(font, vp)
	_draw_field()
	_draw_basket()
	_draw_backpack(font)


func _draw_banner(font: Font, vp: Vector2) -> void:
	var c: Color = TRACK_COLORS[track]
	var r := vp.y * 0.035
	var center := Vector2(vp.x * 0.5 - vp.y * 0.28, vp.y * 0.05)
	if track == "piccola":
		_draw_flower(center, r, c)
	else:
		_draw_star(center, r, c)
	var who := "Tocca alla piccola" if track == "piccola" else "Tocca alla grande"
	draw_string(font, center + Vector2(r * 1.6, r * 0.45), "%s  ·  %s" % [who, str(level.get("title", ""))],
		HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(vp.y * 0.035), 8), TEXT)
	# pallini dei livelli della giocatrice di turno
	var n: int = levels[track].size()
	for i in n:
		var p := Vector2(vp.x * 0.5 + (i - (n - 1) / 2.0) * vp.y * 0.03, vp.y * 0.085)
		draw_circle(p, vp.y * 0.008, c if i <= int(progress[track]) else Color(c, 0.25))


func _draw_field() -> void:
	var f := field_rect()
	var c := cell_size()
	for y in runner.size.y:
		for x in runner.size.x:
			var r := Rect2(f.position + Vector2(x, y) * c, Vector2(c, c))
			draw_rect(r.grow(-c * 0.02), GRASS if (x + y) % 2 == 0 else GRASS_2)
			var center := r.get_center()
			match runner.cell(Vector2i(x, y)):
				"B":
					for k in 5:
						var a := TAU * k / 5.0
						draw_circle(center + Vector2(cos(a), sin(a)) * c * 0.17, c * 0.2, BUSH)
					draw_circle(center, c * 0.2, BUSH.lightened(0.1))
				"W":
					draw_rect(r.grow(-c * 0.04), WATER)
					for k in 3:
						var yy := r.position.y + c * (0.3 + 0.2 * k)
						var pts := PackedVector2Array()
						for j in 9:
							pts.append(Vector2(r.position.x + c * (0.1 + j * 0.1), yy + sin(j * 1.6 + _blink * 3.0) * c * 0.03))
						draw_polyline(pts, WATER.lightened(0.35), c * 0.03, true)
				"R":
					draw_colored_polygon(PackedVector2Array([center + Vector2(-0.35, 0.25) * c, center + Vector2(-0.25, -0.15) * c,
						center + Vector2(0.05, -0.3) * c, center + Vector2(0.32, -0.08) * c, center + Vector2(0.36, 0.25) * c]), ROCK)
				"*":
					if not (state in [State.RUNNING, State.WIN] and _picked.has(Vector2i(x, y))):
						_draw_flower(center, c * 0.16, FLOWER)
	# la mamma (grande, ferma) e il piccolo (si muove)
	var mother := _cell_center(Vector2(runner.mother))
	_draw_hedgehog(mother, c * 0.46, -1, state == State.WIN)
	var t := 1.0 - clampf(_timer / step_time, 0.0, 1.0) if state == State.RUNNING else 1.0
	var p := _cub_from.lerp(_cub_to, smoothstep(0.0, 1.0, t))
	var pos := _cell_center(p)
	if _cub_jump and state == State.RUNNING:
		pos.y -= sin(t * PI) * c * 0.5
	if state == State.FAIL:
		pos.x += sin(_blink * 40.0) * c * 0.04  # si scuote: "non riesco!"
	if state == State.WIN:
		pos = mother.lerp(pos, 0.55)
		for k in 3:  # cuoricini
			var hp := mother + Vector2((k - 1) * c * 0.35, -c * (0.6 + fmod(_blink * 0.6 + k * 0.3, 0.8)))
			_draw_heart(hp, c * 0.12, FLOWER)
	_draw_hedgehog(pos, c * 0.3, _facing.x if _facing.x != 0 else 1, false)


func _draw_hedgehog(pos: Vector2, r: float, dir: int, happy: bool) -> void:
	# aculei: triangoli sul dorso
	for k in 9:
		var a := PI + PI * (k + 0.5) / 9.0
		var base := pos + Vector2(cos(a) * r * 0.9, sin(a) * r * 0.65)
		var tip := pos + Vector2(cos(a) * r * 1.35, sin(a) * r * 1.05)
		var side := Vector2(-sin(a), cos(a)) * r * 0.18
		draw_colored_polygon(PackedVector2Array([base - side, tip, base + side]), HEDGEHOG.darkened(0.25))
	draw_set_transform(pos, 0.0, Vector2(1.0, 0.7))
	draw_circle(Vector2.ZERO, r, HEDGEHOG)
	draw_set_transform(Vector2.ZERO)
	var face := pos + Vector2(dir * r * 0.62, r * 0.12)
	draw_circle(face, r * 0.42, HEDGEHOG_FACE)
	draw_circle(face + Vector2(dir * r * 0.38, r * 0.05), r * 0.1, Color(0.2, 0.15, 0.12))  # naso
	var eye := face + Vector2(dir * r * 0.08, -r * 0.12)
	if happy:
		draw_arc(eye, r * 0.08, PI, TAU, 8, Color(0.15, 0.1, 0.1), r * 0.04)
	else:
		draw_circle(eye, r * 0.07, Color(0.15, 0.1, 0.1))
	draw_circle(pos + Vector2(-dir * r * 0.3, r * 0.68), r * 0.13, HEDGEHOG.darkened(0.3))  # zampette
	draw_circle(pos + Vector2(dir * r * 0.3, r * 0.68), r * 0.13, HEDGEHOG.darkened(0.3))


func _draw_basket() -> void:
	var vp := get_viewport_rect().size
	if symbols().is_empty():
		return
	var first := basket_rect(0)
	var last := basket_rect(symbols().size() - 1)
	draw_rect(Rect2(first.position - Vector2.ONE * vp.y * 0.012, last.end - first.position + Vector2.ONE * vp.y * 0.024), PANEL)
	for i in symbols().size():
		var r := basket_rect(i)
		draw_rect(r, SLOT.lightened(0.08) if i != cursor else SLOT.lightened(0.25))
		draw_symbol(str(symbols()[i]), r)


func _draw_backpack(font: Font) -> void:
	var vp := get_viewport_rect().size
	var first := slot_rect(0)
	var last := slot_rect(slot_count() - 1)
	# lo zaino: un rettangolo con la patta sopra
	var bag := Rect2(first.position - Vector2.ONE * vp.y * 0.015, last.end - first.position + Vector2.ONE * vp.y * 0.03)
	draw_rect(bag, Color(0.45, 0.33, 0.25))
	draw_rect(Rect2(bag.position - Vector2(0, vp.y * 0.012), Vector2(bag.size.x, vp.y * 0.02)), Color(0.38, 0.27, 0.2))
	for i in slot_count():
		var r := slot_rect(i)
		var col := SLOT
		if state == State.RUNNING and i == step_index:
			col = ACTIVE
		elif i == fail_slot and fmod(_blink, 0.5) < 0.3:
			col = WARN
		draw_rect(r, col)
		if i < program.size():
			draw_symbol(program[i], r)
	var g := go_rect()
	var go_col := GO if (state == State.EDIT and not program.is_empty()) else GO.darkened(0.5)
	draw_circle(g.get_center(), g.size.x * 0.5, go_col)
	draw_string(font, g.get_center() + Vector2(-g.size.x * 0.5, g.size.y * 0.12), "VAI!", HORIZONTAL_ALIGNMENT_CENTER,
		g.size.x, maxi(int(g.size.y * 0.3), 8), TEXT)


## Un simbolo dentro il rettangolo r: cibo con freccia, o carezza.
func draw_symbol(sym: String, r: Rect2) -> void:
	var c := r.get_center() + Vector2(-r.size.x * 0.08, -r.size.y * 0.06)
	var s := r.size.x * 0.28
	match sym:
		"right":  # carota
			draw_colored_polygon(PackedVector2Array([c + Vector2(-s, -s * 0.35), c + Vector2(-s, s * 0.35), c + Vector2(s, 0)]), Color(0.95, 0.58, 0.3))
			for k in 3:
				draw_line(c + Vector2(-s, 0), c + Vector2(-s * 1.4, (k - 1) * s * 0.4), Color(0.4, 0.7, 0.35), s * 0.15)
		"up":  # mela
			draw_circle(c + Vector2(-s * 0.3, 0), s * 0.6, Color(0.86, 0.45, 0.42))
			draw_circle(c + Vector2(s * 0.3, 0), s * 0.6, Color(0.86, 0.45, 0.42))
			draw_line(c + Vector2(0, -s * 0.5), c + Vector2(s * 0.15, -s * 0.9), Color(0.4, 0.3, 0.2), s * 0.12)
		"down":  # pera
			draw_circle(c + Vector2(0, s * 0.25), s * 0.6, Color(0.72, 0.82, 0.45))
			draw_circle(c + Vector2(0, -s * 0.35), s * 0.38, Color(0.72, 0.82, 0.45))
			draw_line(c + Vector2(0, -s * 0.7), c + Vector2(0, -s), Color(0.4, 0.3, 0.2), s * 0.12)
		"left":  # fragola
			draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.7, -s * 0.4), c + Vector2(s * 0.7, -s * 0.4), c + Vector2(0, s * 0.8)]), Color(0.9, 0.5, 0.6))
			draw_circle(c + Vector2(0, -s * 0.4), s * 0.7, Color(0.9, 0.5, 0.6))
			draw_line(c + Vector2(-s * 0.4, -s * 0.95), c + Vector2(s * 0.4, -s * 0.95), Color(0.4, 0.7, 0.35), s * 0.2)
		"jump":  # carezza: una manina con un cuoricino
			var hand := Color(0.95, 0.82, 0.7)
			draw_circle(c + Vector2(0, s * 0.2), s * 0.55, hand)
			for k in 4:
				draw_line(c + Vector2((k - 1.5) * s * 0.3, s * 0.0), c + Vector2((k - 1.5) * s * 0.33, -s * 0.75), hand, s * 0.24)
			draw_line(c + Vector2(-s * 0.45, s * 0.25), c + Vector2(-s * 0.85, -s * 0.15), hand, s * 0.24)
			_draw_heart(c + Vector2(s * 0.75, -s * 0.7), s * 0.28, FLOWER)
	_draw_arrow(sym, Rect2(r.position + r.size * Vector2(0.58, 0.58), r.size * 0.38))


## Freccia grande in basso a destra: dice dove va il riccetto (per chi non sa leggere).
func _draw_arrow(sym: String, r: Rect2) -> void:
	var c := r.get_center()
	var s := r.size.x * 0.42
	draw_circle(c, r.size.x * 0.5, Color(1, 1, 1, 0.85))
	var col := Color(0.25, 0.3, 0.32)
	if sym == "jump":  # arco di salto
		var pts := PackedVector2Array()
		for k in 9:
			var a := PI * k / 8.0
			pts.append(c + Vector2(-cos(a) * s, -sin(a) * s * 0.9 + s * 0.4))
		draw_polyline(pts, col, s * 0.25, true)
		draw_colored_polygon(PackedVector2Array([c + Vector2(s * 1.1, s * 0.15), c + Vector2(s * 0.7, s * 0.6), c + Vector2(s * 0.75, s * 0.05)]), col)
		return
	var dir := Vector2(Runner.MOVES.get(sym, Vector2i(1, 0)))
	var perp := Vector2(-dir.y, dir.x)
	draw_line(c - dir * s, c + dir * s * 0.2, col, s * 0.35)
	draw_colored_polygon(PackedVector2Array([c + dir * s, c + dir * s * 0.1 + perp * s * 0.6, c + dir * s * 0.1 - perp * s * 0.6]), col)


func _draw_flower(c: Vector2, r: float, col: Color) -> void:
	for k in 5:
		var a := TAU * k / 5.0
		draw_circle(c + Vector2(cos(a), sin(a)) * r * 0.6, r * 0.45, col)
	draw_circle(c, r * 0.35, Color(0.98, 0.9, 0.7))


func _draw_star(c: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 10:
		var a := -PI / 2.0 + PI * k / 5.0
		pts.append(c + Vector2(cos(a), sin(a)) * (r if k % 2 == 0 else r * 0.45))
	draw_colored_polygon(pts, col)


func _draw_heart(c: Vector2, r: float, col: Color) -> void:
	draw_circle(c + Vector2(-r * 0.5, 0), r * 0.55, col)
	draw_circle(c + Vector2(r * 0.5, 0), r * 0.55, col)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 1.02, r * 0.15), c + Vector2(r * 1.02, r * 0.15), c + Vector2(0, r * 1.2)]), col)
