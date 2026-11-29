extends BodyGame
## Minigioco "Bolle" (un giocatore): le bolle salgono dal basso, si scoppiano
## toccandole con la mano destra (la sinistra è ignorata: BodyColliders.play_part).
## Normale +1, dorata +3, spinosa -3. Partita di round_time secondi, con record della
## sessione. Ogni level_time secondi si sale di livello: a ogni livello le bolle salgono
## più veloci, nascono più spesso, sono più piccole e ci sono più spinose. Tutti questi
## valori si cambiano dal pannello F2 e restano salvati (sezione "bubbles").
## Si parte (e si riparte) con l'azione "game_start": braccio alzato (GestureController)
## oppure Invio.
## Giocatori e capacità richieste sono in game.json (BodyGame li manda al tracker).
## Funziona con qualsiasi sensore che dia effettori (mani dalla pose, tocchi di un LiDAR);
## senza pose il gesto di avvio non c'è, ma resta Invio.

enum State { WAITING, PLAYING, RESULTS }

const BG_TOP := Color(0.05, 0.1, 0.16)
const BG_BOTTOM := Color(0.08, 0.2, 0.26)
const TEXT_COLOR := Color(0.92, 0.97, 1.0)

## Valori di partenza (livello 1); quelli in SETTINGS_ITEMS si cambiano da F2.
@export var round_time: float = 60.0
## Ogni quanti secondi si sale di livello.
@export var level_time: float = 12.0
## Se false le bolle non nascono da sole (test).
@export var auto_spawn: bool = true
## Secondi tra una bolla e l'altra al livello 1.
@export var spawn_interval_start: float = 0.9
@export var golden_chance: float = 0.08
@export var spiky_chance: float = 0.12
## Raggio delle bolle, in frazione dell'altezza dello schermo (livello 1).
@export var radius_min_ratio: float = 0.07
@export var radius_max_ratio: float = 0.11
## Velocità di salita al livello 1, in altezze dello schermo al secondo.
@export var speed_start_ratio: float = 0.12
## Aumenti per ogni livello in più (in percentuale, rispetto al livello 1).
@export var speed_step: int = 20  # velocità +%
@export var spawn_step: int = 20  # bolle al secondo +%
@export var spiky_step: int = 3  # spinose: punti percentuali in più
@export var shrink_step: int = 5  # raggio −%
## Limiti perché i livelli alti restino giocabili.
const MAX_SPIKY := 0.4
const MIN_RADIUS_SCALE := 0.5
const SETTINGS := "bubbles"
## Impostazioni da F2: proprietà, etichetta, minimo, massimo, passo, unità.
const SETTINGS_ITEMS := [
	["round_time", "Durata partita", 30, 300, 15, " s"],
	["level_time", "Livello su ogni", 5, 30, 1, " s"],
	["speed_step", "Velocità per livello", 0, 50, 5, " %"],
	["spawn_step", "Bolle in più per livello", 0, 50, 5, " %"],
	["spiky_step", "Spinose in più per livello", 0, 10, 1, " %"],
	["shrink_step", "Bolle più piccole per livello", 0, 20, 1, " %"],
]
## Secondi della scritta "Livello N" quando si sale.
@export var level_banner_time: float = 1.5
## Secondi sui risultati prima di poter ripartire.
@export var results_cooldown: float = 3.0

var state: State = State.WAITING
var score: int = 0
## Miglior punteggio da quando il gioco è aperto.
var best: int = 0
var new_record: bool = false
var time_left: float = 0.0
var level: int = 1
var _banner_left: float = 0.0

var _spawn_timer: float = 0.0
var _results_time: float = 0.0
var _rng := RandomNumberGenerator.new()

@onready var bubbles_root: Node2D = $Bubbles
@onready var title_label: Label = $HUD/Title
@onready var timer_label: Label = $HUD/Timer
@onready var score_label: Label = $HUD/Score


func _game_ready() -> void:
	_rng.randomize()
	_load_settings()
	_add_panel_items()
	_set_state(State.WAITING)


func _process(delta: float) -> void:
	match state:
		State.WAITING:
			if Input.is_action_just_pressed(&"game_start"):
				start_round()
		State.PLAYING:
			time_left -= delta
			var lv := level_at(round_time - time_left)
			if lv != level:
				level = lv
				_banner_left = level_banner_time
			_banner_left = maxf(_banner_left - delta, 0.0)
			title_label.text = "Livello %d" % level if _banner_left > 0.0 else ""
			if auto_spawn:
				_spawn_timer -= delta
				if _spawn_timer <= 0.0:
					_spawn_random()
					_spawn_timer = spawn_interval()
			if time_left <= 0.0:
				end_round()
		State.RESULTS:
			_results_time += delta
			if _results_time >= results_cooldown and Input.is_action_just_pressed(&"game_start"):
				start_round()
	_update_hud()
	queue_redraw()


func start_round() -> void:
	score = 0
	new_record = false
	_clear_bubbles()
	time_left = round_time
	level = 1
	_banner_left = level_banner_time
	_spawn_timer = 0.0
	_set_state(State.PLAYING)


func end_round() -> void:
	time_left = 0.0
	_clear_bubbles()
	_results_time = 0.0
	new_record = score > best
	best = maxi(best, score)
	_set_state(State.RESULTS)


func spawn_bubble(pos: Vector2, kind: Bubble.Kind = Bubble.Kind.NORMAL, radius: float = -1.0, speed: float = -1.0) -> Bubble:
	var h := get_viewport_rect().size.y
	if radius < 0.0:
		radius = h * _rng.randf_range(radius_min_ratio, radius_max_ratio) * radius_scale()
	if speed < 0.0:
		speed = h * speed_ratio() * _rng.randf_range(0.85, 1.15)
	var b := Bubble.new().setup(kind, pos, radius, speed)
	b.popped.connect(_on_bubble_popped)
	bubbles_root.add_child(b)
	return b


func get_bubbles() -> Array[Bubble]:
	var out: Array[Bubble] = []
	for c in bubbles_root.get_children():
		if c is Bubble and not (c as Bubble).is_popped:
			out.append(c)
	return out


func _spawn_random() -> void:
	var size := get_viewport_rect().size
	var r := size.y * _rng.randf_range(radius_min_ratio, radius_max_ratio) * radius_scale()
	var kind := Bubble.Kind.NORMAL
	var roll := _rng.randf()
	var spiky := spiky_ratio()
	if roll < spiky:
		kind = Bubble.Kind.SPIKY
	elif roll < spiky + golden_chance:
		kind = Bubble.Kind.GOLDEN
	spawn_bubble(Vector2(_rng.randf_range(r * 1.5, size.x - r * 1.5), size.y + r), kind, r)


func _on_bubble_popped(bubble: Bubble, _player_id: StringName) -> void:
	if state == State.PLAYING:
		score += bubble.points()


func _clear_bubbles() -> void:
	for c in bubbles_root.get_children():
		c.queue_free()


# --- Livelli ------------------------------------------------------------------------------

## Livello dopo `elapsed` secondi di partita (1, poi +1 ogni level_time).
func level_at(elapsed: float) -> int:
	return 1 + int(maxf(elapsed, 0.0) / maxf(level_time, 0.1))


## Velocità di salita del livello attuale (altezze dello schermo al secondo).
func speed_ratio() -> float:
	return speed_start_ratio * (1.0 + speed_step / 100.0 * (level - 1))


## Secondi tra una bolla e l'altra al livello attuale.
func spawn_interval() -> float:
	return spawn_interval_start / (1.0 + spawn_step / 100.0 * (level - 1))


## Probabilità di una bolla spinosa al livello attuale.
func spiky_ratio() -> float:
	return minf(spiky_chance + spiky_step / 100.0 * (level - 1), MAX_SPIKY)


## Fattore del raggio al livello attuale (1 = livello 1).
func radius_scale() -> float:
	return maxf(1.0 - shrink_step / 100.0 * (level - 1), MIN_RADIUS_SCALE)


# --- Impostazioni (F2, salvate) ------------------------------------------------------------

## Legge le impostazioni salvate; dove manca un valore resta quello della scena.
func _load_settings() -> void:
	for it: Array in SETTINGS_ITEMS:
		var saved: Variant = AppSettings.get_value(SETTINGS, it[0], null)
		if saved != null:
			set_setting(it[0], float(saved), false)


## Cambia un'impostazione (nei limiti) e la salva. Vale dalla prossima partita.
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
		ActionPanel.add_item(StringName("bubbles_" + prop), it[1],
			func() -> String: return "%d%s" % [int(get(prop)), unit],
			func(d: int) -> void: set_setting(prop, float(get(prop)) + d * step), Callable(), self)


func _set_state(s: State) -> void:
	state = s
	match s:
		State.WAITING:
			title_label.text = "BOLLE\nAlza un braccio per iniziare"
		State.PLAYING:
			title_label.text = ""
		State.RESULTS:
			title_label.text = _results_text()


func _results_text() -> String:
	var s := "Tempo scaduto!\n%d punti · livello %d" % [score, level]
	if new_record and score > 0:
		s += " — nuovo record!"
	return s


func _update_hud() -> void:
	timer_label.text = "%d" % ceili(time_left) if state == State.PLAYING else ""
	score_label.text = "Punti  %d\nRecord  %d" % [score, best]
	if state == State.PLAYING:
		score_label.text += "\nLivello  %d" % level
	if state == State.RESULTS and _results_time >= results_cooldown and not title_label.text.ends_with("ancora"):
		title_label.text = _results_text() + "\n\nAlza un braccio per giocare ancora"
	elif state == State.WAITING:
		var someone := not BodyInput.get_players().is_empty()
		title_label.text = "BOLLE\n" + ("Alza un braccio per iniziare" if someone else "Mettiti davanti alla camera")


func _draw() -> void:
	var size := get_viewport_rect().size
	var steps := 12
	for i in steps:
		var y0 := size.y * i / steps
		draw_rect(Rect2(0, y0, size.x, size.y / steps + 1.0), BG_TOP.lerp(BG_BOTTOM, float(i) / (steps - 1)))
