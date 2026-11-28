class_name GestureController
extends Node
## Trasforma un gesto del corpo in un'azione dell'Input Map (SPEC §6.3).
## Isteresi (soglia di attivazione > soglia di rilascio) e tempo minimo evitano falsi
## positivi. L'azione resta premuta finché almeno un giocatore fa il gesto.
## Gira prima degli altri nodi (process_priority negativa), così nello stesso frame
## Input.is_action_just_pressed() vede già il gesto.

signal activated(player_id: StringName)
signal deactivated(player_id: StringName)

enum Gesture {
	ANY_ARM_RAISED,  ## almeno un braccio alzato (BodyMetrics.arm_raised)
	BOTH_ARMS_RAISED,  ## entrambe le braccia alzate
	ARMS_SPREAD,  ## braccia aperte: arms_spread / 3
	# Mani (capacità "hands"); `side` sceglie la mano, vuoto = una qualsiasi.
	HAND_CLOSED,  ## pugno chiuso: 1 − open
	PINCH,  ## pollice e indice che si toccano
	# Faccia (capacità "face"). Angoli: pieno valore a `head_angle` gradi.
	MOUTH_OPEN,  ## bocca aperta
	SMILE,  ## sorriso
	BROWS_UP,  ## sopracciglia alzate
	HEAD_TURN_LEFT,  ## testa girata verso sinistra sullo schermo
	HEAD_TURN_RIGHT,  ## testa girata verso destra sullo schermo
	HEAD_UP,  ## testa in su
	HEAD_DOWN,  ## testa in giù
	HEAD_TILT_LEFT,  ## testa inclinata verso sinistra sullo schermo
	HEAD_TILT_RIGHT,  ## testa inclinata verso destra sullo schermo
}

@export var gesture: Gesture = Gesture.ANY_ARM_RAISED
@export var action: StringName = &"game_start"
## Vuoto = qualsiasi giocatore.
@export var player_id: StringName = &""
@export_range(0.0, 1.0) var threshold_on: float = 0.7
@export_range(0.0, 1.0) var threshold_off: float = 0.4
## Secondi sopra la soglia prima di attivare.
@export var hold_time: float = 0.4
## Per i gesti delle mani: "l", "r" o vuoto (una qualsiasi).
@export var side: String = ""
## Per i gesti della testa: gradi che valgono 1 (es. 25 = girata di 25° → gesto pieno).
@export var head_angle: float = 25.0

var _held: Dictionary = {}  # id -> secondi sopra soglia
var _active: Dictionary = {}  # id -> true


func _ready() -> void:
	process_priority = -10
	if not InputMap.has_action(action):
		push_warning("GestureController: l'azione '%s' non esiste nell'Input Map" % action)


func _exit_tree() -> void:
	if not _active.is_empty() and InputMap.has_action(action):
		Input.action_release(action)


func is_active(id: StringName = &"") -> bool:
	return _active.has(id) if id != &"" else not _active.is_empty()


func value_for(p: PlayerState) -> float:
	var v: float
	match gesture:
		Gesture.ANY_ARM_RAISED:
			v = maxf(_nz(BodyMetrics.arm_raised(p, "l")), _nz(BodyMetrics.arm_raised(p, "r")))
		Gesture.BOTH_ARMS_RAISED:
			v = minf(_nz(BodyMetrics.arm_raised(p, "l")), _nz(BodyMetrics.arm_raised(p, "r")))
		Gesture.ARMS_SPREAD:
			v = clampf(_nz(BodyMetrics.arms_spread(p)) / 3.0, 0.0, 1.0)
		Gesture.HAND_CLOSED:
			v = _hands(p, func(s: String) -> float:
				var o := BodyMetrics.hand_open(p, s)
				return NAN if is_nan(o) else 1.0 - o)
		Gesture.PINCH:
			v = _hands(p, func(s: String) -> float: return BodyMetrics.hand_pinch(p, s))
		Gesture.MOUTH_OPEN:
			v = _nz(BodyMetrics.face_value(p, "mouth_open"))
		Gesture.SMILE:
			v = _nz(BodyMetrics.face_value(p, "smile"))
		Gesture.BROWS_UP:
			v = _nz(BodyMetrics.face_value(p, "brows_up"))
		Gesture.HEAD_TURN_LEFT:
			v = _angle(p, "yaw", -1.0)
		Gesture.HEAD_TURN_RIGHT:
			v = _angle(p, "yaw", 1.0)
		Gesture.HEAD_UP:
			v = _angle(p, "pitch", 1.0)
		Gesture.HEAD_DOWN:
			v = _angle(p, "pitch", -1.0)
		Gesture.HEAD_TILT_LEFT:
			v = _angle(p, "roll", -1.0)
		Gesture.HEAD_TILT_RIGHT:
			v = _angle(p, "roll", 1.0)
	return clampf(v, 0.0, 1.0)


## Il valore più alto tra le mani ammesse da `side` (0 se nessuna mano è vista).
func _hands(p: PlayerState, f: Callable) -> float:
	var best := 0.0
	for s in (["l", "r"] if side.is_empty() else [side]):
		best = maxf(best, _nz(f.call(s)))
	return best


## Angolo della testa nella direzione `sign`, 1 a head_angle gradi.
func _angle(p: PlayerState, value_name: String, sign: float) -> float:
	return clampf(_nz(BodyMetrics.face_value(p, value_name)) * sign / maxf(head_angle, 1.0), 0.0, 1.0)


func _process(delta: float) -> void:
	var seen := {}
	for p in BodyInput.get_players():
		if player_id != &"" and p.id != player_id:
			continue
		seen[p.id] = true
		var v := value_for(p)
		if _active.has(p.id):
			if v < threshold_off:
				_set_active(p.id, false)
		elif v >= threshold_on:
			_held[p.id] = float(_held.get(p.id, 0.0)) + delta
			if _held[p.id] >= hold_time:
				_set_active(p.id, true)
		else:
			_held[p.id] = 0.0
	for id: StringName in _active.keys():
		if not seen.has(id):
			_set_active(id, false)
	for id: StringName in _held.keys():
		if not seen.has(id):
			_held.erase(id)


func _set_active(id: StringName, on: bool) -> void:
	var was_any := not _active.is_empty()
	if on:
		_active[id] = true
		activated.emit(id)
	else:
		_active.erase(id)
		_held[id] = 0.0
		deactivated.emit(id)
	var now_any := not _active.is_empty()
	if now_any != was_any and InputMap.has_action(action):
		if now_any:
			Input.action_press(action)
		else:
			Input.action_release(action)


static func _nz(v: float) -> float:
	return 0.0 if is_nan(v) else v
