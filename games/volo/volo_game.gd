extends BodyGame
## Vola! (un giocatore, in piedi davanti alla camera): le braccia aperte sono le ali di un
## uccellino visto da dietro. Dal fondo arrivano degli anelli: bisogna esserci dentro
## quando arrivano. Comandi (Wings): braccia inclinate → destra/sinistra; braccia sopra le
## spalle → su, verso i fianchi → giù; braccia chiuse → pausa. Anche con le frecce.
## Partita a tempo; ogni level_time si sale di livello: anelli più veloci, più frequenti,
## più piccoli. Valori regolabili da F2 e salvati (sezione "volo").

enum State { WAITING, PLAYING, RESULTS }

const Wings := preload("res://games/volo/wings.gd")

const SKY_TOP := Color(0.36, 0.6, 0.72)
const SKY_BOTTOM := Color(0.75, 0.86, 0.84)
const CLOUD := Color(1, 1, 1, 0.55)
const RING := Color(0.96, 0.96, 0.9)
const RING_NEAR := Color(0.62, 0.9, 0.7)
const RING_MISS := Color(0.5, 0.55, 0.6, 0.6)
const BIRD := Color(0.95, 0.62, 0.38)
const BIRD_DARK := Color(0.7, 0.4, 0.26)
const BIRD_LIGHT := Color(1.0, 0.86, 0.7)
const TEXT_COLOR := Color(0.98, 0.99, 1.0)

## Valori del livello 1 (quelli in SETTINGS_ITEMS si cambiano da F2).
@export var round_time: float = 60.0
@export var level_time: float = 12.0
## Secondi perché un anello arrivi dal fondo fino all'uccellino.
@export var approach_time: float = 3.0
## Secondi tra un anello e il successivo.
@export var spawn_interval_start: float = 2.0
## Raggio dell'anello quando arriva, in frazione dell'altezza dello schermo.
@export var ring_radius_ratio: float = 0.15
## Velocità massima dell'uccellino, in altezze dello schermo al secondo (al 100 %).
@export var bird_speed_ratio: float = 0.8
## Aumenti per ogni livello in più (percentuali rispetto al livello 1).
@export var speed_step: int = 15  # anelli più veloci +%
@export var spawn_step: int = 15  # anelli più frequenti +%
@export var shrink_step: int = 5  # anelli più piccoli −%
## Sensibilità delle ali (velocità dell'uccellino), in percentuale.
@export var sensitivity: int = 100
## Soglie delle ali: sotto `dead` non succede niente, da `full` in su comando pieno.
@export var roll_dead_deg: float = 6.0
@export var roll_full_deg: float = 30.0
@export var lift_dead: float = 0.2
@export var lift_full: float = 0.8
## Braccia aperte: polsi lontani almeno tanto (in larghezze di spalle).
@export var open_span: float = 2.2
## Secondi a braccia aperte per partire, e chiuse per mettere in pausa.
@export var open_hold: float = 0.6
@export var close_hold: float = 0.4
## Se false gli anelli non nascono da soli (test).
@export var auto_spawn: bool = true
@export var results_cooldown: float = 3.0
@export var level_banner_time: float = 1.5

const MIN_RING_SCALE := 0.5
const SETTINGS := "volo"
## Impostazioni da F2: proprietà, etichetta, minimo, massimo, passo, unità.
const SETTINGS_ITEMS := [
	["round_time", "Durata partita", 30, 300, 15, " s"],
	["level_time", "Livello su ogni", 5, 30, 1, " s"],
	["sensitivity", "Sensibilità delle ali", 50, 200, 10, " %"],
	["speed_step", "Anelli più veloci per livello", 0, 50, 5, " %"],
	["spawn_step", "Anelli in più per livello", 0, 50, 5, " %"],
	["shrink_step", "Anelli più piccoli per livello", 0, 20, 1, " %"],
]

var state: State = State.WAITING
var paused: bool = false
var score: int = 0
var best: int = 0
var new_record: bool = false
var level: int = 1
var time_left: float = 0.0
## Posizione dell'uccellino (pixel) e comando attuale (-1..1 per asse; y negativo = su).
var bird := Vector2.ZERO
var steer := Vector2.ZERO
## Anelli in volo: {"target": Vector2, "t": 0..1 avvicinamento, "done": "", "fade": s}
var rings: Array[Dictionary] = []
## Ultima lettura delle ali (per il disegno).
var wings: Dictionary = {}

var _open_time: float = 0.0
var _closed_time: float = 0.0
var _spawn_timer: float = 0.0
var _results_time: float = 0.0
var _banner_left: float = 0.0
var _last_target := Vector2(-1, -1)
var _clouds: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()

@onready var title_label: Label = $HUD/Title
@onready var timer_label: Label = $HUD/Timer
@onready var score_label: Label = $HUD/Score


func _game_ready() -> void:
	_rng.randomize()
	_load_settings()
	_add_panel_items()
	bird = home()
	for i in 10:
		_clouds.append({"dir": Vector2.RIGHT.rotated(_rng.randf() * TAU), "t": _rng.randf()})
	_set_state(State.WAITING)


# --- Ciclo ---------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_read_wings(delta)
	match state:
		State.WAITING:
			_fly(delta)
			if Input.is_action_just_pressed(&"game_start") or _open_time >= open_hold:
				start_round()
		State.PLAYING:
			paused = _closed_time >= close_hold and _keyboard_steer() == Vector2.ZERO
			if not paused:
				_play(delta)
		State.RESULTS:
			_fly(delta)
			_results_time += delta
			if _results_time >= results_cooldown and (Input.is_action_just_pressed(&"game_start") or _open_time >= open_hold):
				start_round()
	_move_clouds(delta)
	_update_hud()
	queue_redraw()


func _play(delta: float) -> void:
	time_left -= delta
	var lv := level_at(round_time - time_left)
	if lv != level:
		level = lv
		_banner_left = level_banner_time
	_banner_left = maxf(_banner_left - delta, 0.0)
	_fly(delta)
	if auto_spawn:
		_spawn_timer -= delta
		if _spawn_timer <= 0.0:
			spawn_ring()
			_spawn_timer = spawn_interval()
	_advance_rings(delta)
	if time_left <= 0.0:
		end_round()


func start_round() -> void:
	score = 0
	new_record = false
	level = 1
	time_left = round_time
	rings.clear()
	_last_target = bird
	_spawn_timer = 0.0
	_banner_left = level_banner_time
	_open_time = 0.0
	paused = false
	_set_state(State.PLAYING)


func end_round() -> void:
	time_left = 0.0
	rings.clear()
	_results_time = 0.0
	_open_time = 0.0
	new_record = score > best
	best = maxi(best, score)
	_set_state(State.RESULTS)


# --- Ali e volo ----------------------------------------------------------------------------

func _read_wings(delta: float) -> void:
	var players := BodyInput.get_players()
	wings = Wings.read(players[0], open_span) if not players.is_empty() else {"ok": false}
	var open: bool = wings.get("ok", false) and wings.get("open", false)
	_open_time = _open_time + delta if open else 0.0
	_closed_time = _closed_time + delta if not open else 0.0
	var target := Vector2.ZERO
	if open:
		target.x = Wings.axis(rad_to_deg(wings["roll"]), roll_dead_deg, roll_full_deg)
		target.y = -Wings.axis(wings["lift"], lift_dead, lift_full)
	var keys := _keyboard_steer()
	if keys.length() > 0.0:
		target = keys
	# un filo di morbidezza: niente scatti se la pose trema
	steer = steer.lerp(target, clampf(delta * 10.0, 0.0, 1.0))


func _keyboard_steer() -> Vector2:
	return Input.get_vector(&"ui_left", &"ui_right", &"ui_up", &"ui_down")


func _fly(delta: float) -> void:
	var h := get_viewport_rect().size.y
	bird += steer * h * bird_speed_ratio * sensitivity / 100.0 * delta
	var area := fly_area()
	bird = bird.clamp(area.position, area.end)


## Dove può stare l'uccellino (e dove arrivano gli anelli).
func fly_area() -> Rect2:
	var vp := get_viewport_rect().size
	return Rect2(vp * Vector2(0.12, 0.2), vp * Vector2(0.76, 0.6))


func home() -> Vector2:
	return fly_area().get_center()


## Punto di fuga: da qui partono gli anelli e le nuvole.
func horizon() -> Vector2:
	var vp := get_viewport_rect().size
	return Vector2(vp.x * 0.5, vp.y * 0.42)


# --- Anelli --------------------------------------------------------------------------------

## Nuovo anello. Senza posizione: a caso, ma raggiungibile dal precedente.
func spawn_ring(target: Vector2 = Vector2(-1, -1)) -> Dictionary:
	var area := fly_area()
	if target.x < 0.0:
		var h := get_viewport_rect().size.y
		var reach := h * bird_speed_ratio * minf(spawn_interval(), approach_duration()) * 0.7
		var from := _last_target if _last_target.x >= 0.0 else home()
		target = from + Vector2.RIGHT.rotated(_rng.randf() * TAU) * _rng.randf_range(0.3, 1.0) * reach
		target = target.clamp(area.position, area.end)
	_last_target = target
	var r := {"target": target, "t": 0.0, "done": "", "fade": 0.0}
	rings.append(r)
	return r


func _advance_rings(delta: float) -> void:
	for r in rings:
		if r["done"] != "":
			r["fade"] += delta
			continue
		r["t"] = minf(r["t"] + delta / approach_duration(), 1.0)
		if r["t"] >= 1.0:
			if bird.distance_to(r["target"]) <= ring_radius():
				r["done"] = "hit"
				score += 1
			else:
				r["done"] = "miss"
	rings = rings.filter(func(r: Dictionary) -> bool: return r["fade"] < 0.5)


## Posizione e raggio sullo schermo di un anello a metà strada (t 0..1).
func ring_screen(r: Dictionary) -> Array:
	var t: float = r["t"]
	if r["done"] != "":
		t = 1.0 + r["fade"] * 0.6  # passa oltre e si allarga
	var k := t * t
	return [horizon().lerp(r["target"], k), ring_radius() * lerpf(0.05, 1.0, k)]


# --- Livelli -------------------------------------------------------------------------------

func level_at(elapsed: float) -> int:
	return 1 + int(maxf(elapsed, 0.0) / maxf(level_time, 0.1))


func approach_duration() -> float:
	return approach_time / (1.0 + speed_step / 100.0 * (level - 1))


func spawn_interval() -> float:
	return spawn_interval_start / (1.0 + spawn_step / 100.0 * (level - 1))


func ring_radius() -> float:
	var s := maxf(1.0 - shrink_step / 100.0 * (level - 1), MIN_RING_SCALE)
	return get_viewport_rect().size.y * ring_radius_ratio * s


# --- Impostazioni (F2, salvate) ------------------------------------------------------------

func _load_settings() -> void:
	for it: Array in SETTINGS_ITEMS:
		var saved: Variant = AppSettings.get_value(SETTINGS, it[0], null)
		if saved != null:
			set_setting(it[0], float(saved), false)


## Cambia un'impostazione (nei limiti) e la salva.
func set_setting(prop: String, value: float, save: bool = true) -> void:
	for it: Array in SETTINGS_ITEMS:
		if it[0] == prop:
			var v := clampf(value, it[2], it[3])
			set(prop, v if typeof(get(prop)) == TYPE_FLOAT else int(v))
			if save:
				AppSettings.set_value(SETTINGS, prop, get(prop))
			return


func _add_panel_items() -> void:
	for it: Array in SETTINGS_ITEMS:
		var prop: String = it[0]
		var unit: String = it[5]
		var step: int = it[4]
		ActionPanel.add_item(StringName("volo_" + prop), it[1],
			func() -> String: return "%d%s" % [int(get(prop)), unit],
			func(d: int) -> void: set_setting(prop, float(get(prop)) + d * step), Callable(), self)


# --- Scritte -------------------------------------------------------------------------------

func _set_state(s: State) -> void:
	state = s
	title_label.text = ""


func _update_hud() -> void:
	var seen: bool = wings.get("ok", false)
	match state:
		State.WAITING:
			title_label.text = "VOLA!\n" + ("Apri le braccia come ali per partire" if seen else "Mettiti davanti alla camera")
		State.PLAYING:
			if paused:
				title_label.text = "Pausa\nApri le ali per ripartire"
			elif _banner_left > 0.0:
				title_label.text = "Livello %d" % level
			else:
				title_label.text = ""
		State.RESULTS:
			var t := "Tempo scaduto!\n%d anelli · livello %d" % [score, level]
			if new_record and score > 0:
				t += " — nuovo record!"
			if _results_time >= results_cooldown:
				t += "\n\nApri le ali per volare ancora"
			title_label.text = t
	timer_label.text = "%d" % ceili(time_left) if state == State.PLAYING else ""
	score_label.text = "Anelli  %d\nRecord  %d" % [score, best]
	if state == State.PLAYING:
		score_label.text += "\nLivello  %d" % level


# --- Disegno -------------------------------------------------------------------------------

func _move_clouds(delta: float) -> void:
	var speed := 0.15 if state != State.PLAYING or paused else 0.35
	for c in _clouds:
		c["t"] += delta * speed
		if c["t"] > 1.0:
			c["t"] = 0.0
			c["dir"] = Vector2.RIGHT.rotated(_rng.randf() * TAU)


func _draw() -> void:
	var vp := get_viewport_rect().size
	var steps := 14
	for i in steps:
		draw_rect(Rect2(0, vp.y * i / steps, vp.x, vp.y / steps + 1.0), SKY_TOP.lerp(SKY_BOTTOM, float(i) / (steps - 1)))
	for c in _clouds:
		var t: float = c["t"]
		var p: Vector2 = horizon() + c["dir"] * vp.length() * 0.6 * t * t
		var s := vp.y * 0.05 * (0.2 + t * 1.5)
		var col := Color(CLOUD, CLOUD.a * minf(t * 4.0, 1.0))
		for o: Vector2 in [Vector2(-1, 0), Vector2(0, -0.4), Vector2(1, 0)]:
			draw_circle(p + o * s, s * 0.8, col)
	# anelli: prima i lontani, poi i vicini
	var order := rings.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["t"] < b["t"])
	for r: Dictionary in order:
		if r["t"] < 0.85 or r["done"] != "":
			_draw_ring(r)
	_draw_bird()
	for r: Dictionary in order:
		if r["t"] >= 0.85 and r["done"] == "":
			_draw_ring(r)  # quasi arrivati: davanti all'uccellino, si vede se ci si è dentro


func _draw_ring(r: Dictionary) -> void:
	var s := ring_screen(r)
	var pos: Vector2 = s[0]
	var rad: float = s[1]
	var col := RING
	if r["done"] == "miss":
		col = RING_MISS
	elif r["done"] == "hit" or (r["t"] > 0.6 and bird.distance_to(r["target"]) <= ring_radius()):
		col = RING_NEAR  # ci sei dentro
	col.a *= clampf(1.0 - r["fade"] * 2.0, 0.0, 1.0)
	var w := maxf(rad * 0.16, 2.0)
	draw_arc(pos, rad, 0.0, TAU, 48, Color(0, 0, 0, col.a * 0.15), w * 1.5, true)
	draw_arc(pos, rad, 0.0, TAU, 48, col, w, true)
	if r["done"] == "" and r["t"] > 0.3:
		# ombra del punto d'arrivo: dove deve andare l'uccellino
		draw_arc(r["target"], ring_radius(), 0.0, TAU, 48, Color(1, 1, 1, 0.12 * r["t"]), 2.0, true)


func _draw_bird() -> void:
	var s := get_viewport_rect().size.y * 0.07
	var tilt := steer.x * 0.5
	var xf := Transform2D(tilt, bird)
	draw_set_transform_matrix(xf)
	# ali: seguono le braccia (alte, basse, inclinate) se si vedono, se no un po' aperte
	var flap := -steer.y * 0.5
	for side in [-1.0, 1.0]:
		var ang := flap
		if wings.get("ok", false) and wings.get("open", false):
			var sh: Vector2 = wings["shoulder_r"] if side > 0.0 else wings["shoulder_l"]
			var hand: Vector2 = wings["right"] if side > 0.0 else wings["left"]
			var d := hand - sh
			ang = atan2(-d.y, absf(d.x)) - tilt * side
		var root := Vector2(side * 0.3, 0.0) * s
		var tip := root + Vector2(side * cos(ang), -sin(ang)) * 2.2 * s
		var n := (tip - root).normalized().orthogonal() * s
		# due triangoli (ala e piume): non si incrociano mai, comunque stiano le braccia
		draw_colored_polygon(PackedVector2Array([root + n * 0.35, tip, root - n * 0.35]), BIRD_DARK)
		var mid := root.lerp(tip, 0.55)
		draw_colored_polygon(PackedVector2Array([mid + n * 0.25, mid - n * 0.25, mid.lerp(tip, 0.3) + Vector2(0, 0.45) * s]), BIRD_DARK)
	draw_circle(Vector2(0, 0.1) * s, s * 0.6, BIRD)
	draw_circle(Vector2(0, -0.55) * s, s * 0.42, BIRD)
	draw_circle(Vector2(0, 0.25) * s, s * 0.32, BIRD_LIGHT)
	var tail := PackedVector2Array([Vector2(-0.3, 0.6) * s, Vector2(0.3, 0.6) * s, Vector2(0, 1.05) * s])
	draw_colored_polygon(tail, BIRD_DARK)
	draw_set_transform_matrix(Transform2D.IDENTITY)
