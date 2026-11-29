extends BodyGame
## Memory da tavolo, a turno. Le carte stanno coperte sul tavolo: chi ha il turno ne gira
## due tenendo la mano ferma sopra (DwellTarget). Coppia → restano scoperte col colore di
## chi l'ha trovata, un punto e si gioca ancora; carte diverse → restano scoperte
## show_time secondi, si rigirano e tocca al giocatore dopo.
##
## Livelli: 1 disegno ↔ disegno, 2 parola ↔ parola, 3 disegno ↔ parola (ORSO col disegno
## dell'orso). Parole in stampatello maiuscolo. Regole in memory_rules.gd, disegni in
## memory_pictures.gd.
##
## Una mano sola alla volta (BodyColliders.single_effector; con lo scheletro la destra):
## sul tavolo le mani sono tutte uguali e i turni li tiene il gioco ("Tocca a: Giocatore 2").
## Pannello F2: giocatori (1–4), livello (1–3), coppie (3–12), nuova partita; le scelte
## restano per la volta dopo. Tastiera: frecce scelgono la carta, ui_accept la gira,
## game_start (Invio) a partita finita ne comincia un'altra.

const Rules := preload("res://games/memory/memory_rules.gd")
const Pictures := preload("res://games/memory/memory_pictures.gd")
const SETTINGS := "memory"
const LEVEL_NAMES := {1: "disegno e disegno", 2: "parola e parola", 3: "disegno e parola"}

# Colori tenui (niente rosso, blu o giallo saturi: sono i colori dei marker).
const PLAYER_COLORS := [Color(0.35, 0.85, 0.7), Color(0.75, 0.55, 0.95), Color(1.0, 0.62, 0.35), Color(0.95, 0.55, 0.8)]
const BG := Color(0.1, 0.13, 0.14)
const BANNER := Color(0.16, 0.2, 0.22)
const BACK := Color(0.26, 0.34, 0.38)
const BACK_DOT := Color(0.38, 0.5, 0.54)
const FACE := Color(0.96, 0.94, 0.88)
const WORD := Color(0.2, 0.22, 0.26)
const TEXT := Color(0.95, 0.97, 1.0)
const TEXT_DIM := Color(0.7, 0.76, 0.8)
const KEY_CURSOR := Color(1.0, 1.0, 1.0, 0.8)

@export var dwell_time: float = 2.0
## Secondi in cui due carte diverse restano scoperte.
@export var show_time: float = 2.0
## Durata del giro di una carta (animazione).
@export var flip_time: float = 0.25

var rules := Rules.new()
var players: int = 2
var level: int = 1
var pairs: int = 6
## Indice della carta scelta con la tastiera (-1: nessuna, finché non si usano le frecce).
var key_cursor: int = -1

var _targets: Array[DwellTarget] = []
var _again: DwellTarget
var _turn: Array[float] = []  # 0 coperta … 1 scoperta, animato verso lo stato vero
var _show_left: float = 0.0
var _found_flash: float = 0.0
var _rng := RandomNumberGenerator.new()


func _game_ready() -> void:
	_rng.randomize()
	players = clampi(int(AppSettings.get_value(SETTINGS, "players", 2)), Rules.MIN_PLAYERS, Rules.MAX_PLAYERS)
	level = int(AppSettings.get_value(SETTINGS, "level", 1))
	if not Rules.LEVELS.has(level):
		level = 1
	pairs = clampi(int(AppSettings.get_value(SETTINGS, "pairs", 6)), Rules.MIN_PAIRS, Rules.MAX_PAIRS)
	_again = _make_target(&"again")
	_again.selected.connect(func() -> void: new_game())
	get_viewport().size_changed.connect(_layout)
	_add_panel_items()
	new_game()


## Nuova partita con le impostazioni attuali. Nei test: rng con seed e oggetti scelti.
func new_game(rng: RandomNumberGenerator = null, items: Array = []) -> void:
	rules.new_game(players, level, pairs, rng if rng != null else _rng, items)
	for t in _targets:
		t.queue_free()
	_targets.clear()
	_turn.clear()
	for i in rules.cards.size():
		var t := _make_target(StringName("card_%d" % i))
		t.selected.connect(flip_card.bind(i))
		_targets.append(t)
		_turn.append(0.0)
	_show_left = 0.0
	key_cursor = mini(key_cursor, rules.cards.size() - 1)
	_layout()
	_update_targets()


func flip_card(i: int) -> String:
	var r := rules.flip(i)
	match r:
		"miss":
			_show_left = show_time
		"match", "over":
			_found_flash = 1.0
	_update_targets()
	return r


func set_players(n: int) -> void:
	players = clampi(n, Rules.MIN_PLAYERS, Rules.MAX_PLAYERS)
	AppSettings.set_value(SETTINGS, "players", players)
	new_game()


func set_level(n: int) -> void:
	level = Rules.LEVELS[posmod(n - 1, Rules.LEVELS.size())]
	AppSettings.set_value(SETTINGS, "level", level)
	new_game()


func set_pairs(n: int) -> void:
	pairs = clampi(n, Rules.MIN_PAIRS, Rules.MAX_PAIRS)
	AppSettings.set_value(SETTINGS, "pairs", pairs)
	new_game()


static func player_name(i: int) -> String:
	return "Giocatore %d" % (i + 1)


static func player_color(i: int) -> Color:
	return PLAYER_COLORS[i % PLAYER_COLORS.size()]


func _process(delta: float) -> void:
	if rules.phase == Rules.Phase.SHOWING:
		_show_left -= delta
		if _show_left <= 0.0:
			rules.hide_pair()
			_update_targets()
	var step := delta / maxf(flip_time, 0.001)
	for i in _turn.size():
		_turn[i] = move_toward(_turn[i], 1.0 if rules.cards[i]["up"] else 0.0, step)
	_found_flash = maxf(_found_flash - delta * 1.5, 0.0)
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or not event.is_pressed():
		return
	if event.is_action_pressed(&"game_start") and rules.phase == Rules.Phase.OVER:
		new_game()
	elif event.is_action_pressed(&"ui_accept") and key_cursor >= 0:
		flip_card(key_cursor)
	else:
		var cols := grid_size().x
		var d := 0
		if event.is_action_pressed(&"ui_right"):
			d = 1
		elif event.is_action_pressed(&"ui_left"):
			d = -1
		elif event.is_action_pressed(&"ui_down"):
			d = cols
		elif event.is_action_pressed(&"ui_up"):
			d = -cols
		else:
			return
		key_cursor = 0 if key_cursor < 0 else clampi(key_cursor + d, 0, rules.cards.size() - 1)
	get_viewport().set_input_as_handled()


# --- Bersagli a sosta ----------------------------------------------------------------------

func _make_target(id: StringName) -> DwellTarget:
	var t := DwellTarget.new()
	t.name = String(id)
	t.dwell_time = dwell_time
	t.exclusive_group = &"memory"
	add_child(t)
	return t


func _update_targets() -> void:
	var col := player_color(rules.current)
	for i in _targets.size():
		_targets[i].enabled = rules.can_flip(i)
		_targets[i].ring_color = col
	if _again != null:
		_again.enabled = rules.phase == Rules.Phase.OVER


func _layout() -> void:
	for i in _targets.size():
		var r := card_rect(i)
		_targets[i].position = r.get_center()
		_targets[i].set_box_size(r.size * 0.92)
	if _again != null:
		var r := again_rect()
		_again.position = r.get_center()
		_again.set_box_size(r.size)


## Rettangoli in pixel, in proporzione allo schermo.
func banner_rect() -> Rect2:
	var vp := get_viewport_rect().size
	return Rect2(Vector2.ZERO, Vector2(vp.x, vp.y * 0.13))


func grid_area() -> Rect2:
	var vp := get_viewport_rect().size
	return Rect2(vp.x * 0.03, vp.y * 0.16, vp.x * 0.94, vp.y * 0.81)


## Colonne e righe che danno le carte più grandi (carte 3:4, in piedi).
func grid_size() -> Vector2i:
	var n := maxi(rules.cards.size(), 1)
	var a := grid_area().size
	var best := Vector2i(n, 1)
	var best_w := 0.0
	for cols in range(1, n + 1):
		var rows := ceili(float(n) / cols)
		var w := minf(a.x / cols, a.y / rows * 0.75)
		if w > best_w + 0.01:
			best_w = w
			best = Vector2i(cols, rows)
	return best


func card_rect(i: int) -> Rect2:
	var g := grid_size()
	var a := grid_area()
	var cell := Vector2(minf(a.size.x / g.x, a.size.y / g.y * 0.75), 0.0)
	cell.y = cell.x / 0.75
	var total := Vector2(cell.x * g.x, cell.y * g.y)
	var origin := a.position + (a.size - total) / 2.0
	var col := i % g.x
	var row := i / g.x
	# l'ultima riga, se incompleta, va al centro
	var in_row := mini(g.x, rules.cards.size() - row * g.x)
	var shift := (g.x - in_row) * cell.x / 2.0
	var r := Rect2(origin + Vector2(col * cell.x + shift, row * cell.y), cell)
	return r.grow(-cell.x * 0.06)


func again_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var s := Vector2(vp.y * 0.5, vp.y * 0.2)
	return Rect2(Vector2((vp.x - s.x) / 2.0, vp.y * 0.6), s)


# --- Pannello delle azioni (F2) ------------------------------------------------------------

func _add_panel_items() -> void:
	ActionPanel.add_item(&"mem_players", "Giocatori", func() -> String: return str(players),
		func(d: int) -> void: set_players(players + d), Callable(), self)
	ActionPanel.add_item(&"mem_level", "Livello", func() -> String: return "%d · %s" % [level, LEVEL_NAMES[level]],
		func(d: int) -> void: set_level(level + d), Callable(), self)
	ActionPanel.add_item(&"mem_pairs", "Coppie sul tavolo", func() -> String: return str(pairs),
		func(d: int) -> void: set_pairs(pairs + d), Callable(), self)
	ActionPanel.add_item(&"mem_new", "Nuova partita", Callable(), Callable(), func() -> void: new_game(), self)


# --- Disegno -------------------------------------------------------------------------------

func _draw() -> void:
	var vp := get_viewport_rect().size
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, vp), BG)
	for i in rules.cards.size():
		_draw_card(i, font)
	_draw_banner(font)
	if rules.phase == Rules.Phase.OVER:
		_draw_results(font)


func _draw_banner(font: Font) -> void:
	var b := banner_rect()
	draw_rect(b, BANNER)
	var fs := maxi(int(b.size.y * 0.38), 8)
	var y := b.size.y * 0.5 + fs * 0.35
	var x := b.size.y * 0.35
	if rules.phase != Rules.Phase.OVER:
		var col := player_color(rules.current)
		var who := "Tocca a: %s" % player_name(rules.current) if players > 1 else "Trova le coppie!"
		if players > 1:
			draw_circle(Vector2(x + fs * 0.4, b.size.y * 0.5), fs * 0.4, col)
			x += fs * 1.1
		draw_string(font, Vector2(x, y), who, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col if players > 1 else TEXT)
	# punti a destra: un pallino colorato e il numero per ciascuno
	var sfs := maxi(int(b.size.y * 0.3), 8)
	var right := b.size.x - b.size.y * 0.35
	for i in range(players - 1, -1, -1):
		var txt := str(rules.scores[i]) if players > 1 else "%d di %d" % [rules.matched_count(), rules.pairs_count()]
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, sfs).x
		draw_string(font, Vector2(right - w, b.size.y * 0.5 + sfs * 0.35), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, sfs, TEXT)
		right -= w + sfs * 0.8
		draw_circle(Vector2(right, b.size.y * 0.5), sfs * 0.32, player_color(i))
		if i == rules.current and rules.phase != Rules.Phase.OVER and players > 1:
			draw_arc(Vector2(right, b.size.y * 0.5), sfs * 0.55, 0.0, TAU, 24, TEXT, 2.0, true)
		right -= sfs * 1.6
	var lvl := "Livello %d · %s" % [level, LEVEL_NAMES[level]]
	var lfs := maxi(int(b.size.y * 0.2), 6)
	var lw := font.get_string_size(lvl, HORIZONTAL_ALIGNMENT_LEFT, -1, lfs).x
	draw_string(font, Vector2((b.size.x - lw) / 2.0, b.size.y * 0.92), lvl, HORIZONTAL_ALIGNMENT_LEFT, -1, lfs, TEXT_DIM)


func _draw_card(i: int, font: Font) -> void:
	var r := card_rect(i)
	var c := r.get_center()
	var t := _turn[i] if i < _turn.size() else 0.0
	var sx := absf(cos(t * PI))  # giro: si stringe e si riapre
	var face_up := t > 0.5
	var card: Dictionary = rules.cards[i]
	var matched_by := int(card["matched_by"])
	draw_set_transform(c, 0.0, Vector2(maxf(sx, 0.02), 1.0))
	var box := Rect2(-r.size / 2.0, r.size)
	var radius := r.size.x * 0.08
	_rounded_rect(box, radius, FACE if face_up else BACK)
	if face_up:
		if card["face"] == "word":
			_draw_word(str(card["item"]), box, font)
		else:
			Pictures.draw(self, str(card["item"]), Vector2.ZERO, minf(r.size.x, r.size.y) * 0.4, FACE)
	else:
		for v: Vector2 in [Vector2(-0.22, -0.22), Vector2(0.22, -0.22), Vector2(-0.22, 0.22), Vector2(0.22, 0.22), Vector2.ZERO]:
			draw_circle(v * r.size.x, r.size.x * 0.07, BACK_DOT)
	if matched_by >= 0:
		var w := r.size.x * (0.06 + 0.04 * _found_flash)
		_rounded_outline(box, radius, player_color(matched_by), w)
	draw_set_transform(Vector2.ZERO)
	if i == key_cursor:
		draw_rect(r.grow(r.size.x * 0.05), KEY_CURSOR, false, maxf(r.size.x * 0.03, 1.0))


func _draw_word(word: String, box: Rect2, font: Font) -> void:
	# stessa grandezza per tutte le parole finché ci stanno; le lunghe si rimpiccioliscono
	var fs := maxi(int(box.size.y * 0.2), 6)
	var w := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if w > box.size.x * 0.84:
		fs = maxi(int(fs * box.size.x * 0.84 / w), 6)
	draw_string(font, Vector2(box.position.x, fs * 0.36), word, HORIZONTAL_ALIGNMENT_CENTER, box.size.x, fs, WORD)


func _draw_results(font: Font) -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0, 0, 0, 0.6))
	var pw := minf(vp.y * 1.0, vp.x * 0.9)
	var panel := Rect2((vp.x - pw) / 2.0, vp.y * 0.17, pw, vp.y * 0.7)
	_rounded_rect(panel, vp.y * 0.03, BANNER)
	var fs := maxi(int(vp.y * 0.08), 8)
	var w := rules.winners()
	var title := "Bravissimi!"
	if players > 1:
		var names: Array[String] = []
		for i in w:
			names.append(player_name(i))
		title = ("Vince %s!" % names[0]) if w.size() == 1 else "Pari: %s!" % " e ".join(names)
	var col := player_color(w[0]) if players > 1 and w.size() == 1 else TEXT
	draw_string(font, Vector2(0, vp.y * 0.29), title, HORIZONTAL_ALIGNMENT_CENTER, vp.x, fs, col)
	var sfs := maxi(int(vp.y * 0.045), 6)
	for i in players:
		var line := "%s: %d %s" % [player_name(i), rules.scores[i], "coppia" if rules.scores[i] == 1 else "coppie"]
		draw_string(font, Vector2(0, vp.y * 0.4 + i * sfs * 1.3), line, HORIZONTAL_ALIGNMENT_CENTER, vp.x, sfs, player_color(i))
	var a := again_rect()
	_rounded_rect(a, a.size.y * 0.2, Color(0.4, 0.72, 0.5))
	var bfs := maxi(int(a.size.y * 0.32), 6)
	draw_string(font, Vector2(a.position.x, a.get_center().y + bfs * 0.35), "Nuova partita", HORIZONTAL_ALIGNMENT_CENTER, a.size.x, bfs, TEXT)


func _rounded_rect(r: Rect2, radius: float, col: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(radius))
	sb.anti_aliasing = true
	draw_style_box(sb, r)


func _rounded_outline(r: Rect2, radius: float, col: Color, width: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.border_color = col
	sb.set_border_width_all(maxi(int(width), 1))
	sb.set_corner_radius_all(int(radius))
	sb.anti_aliasing = true
	draw_style_box(sb, r)
