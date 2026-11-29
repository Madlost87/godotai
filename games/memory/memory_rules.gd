extends RefCounted
## Regole del Memory, senza grafica (testabili da sole).
##
## Livelli (cosa c'è sulle due carte di una coppia):
##   1 disegno ↔ disegno   2 parola ↔ parola   3 disegno ↔ parola
## A turno: si girano due carte; se sono una coppia restano scoperte, il giocatore prende
## un punto e gioca ancora; altrimenti si rigirano (chi gioca chiama hide_pair() dopo
## averle mostrate) e tocca al giocatore dopo. Finite le coppie la partita è finita.

enum Phase { PICK_FIRST, PICK_SECOND, SHOWING, OVER }

## Parole in stampatello maiuscolo, corte, senza accenti: cose facili da disegnare.
const ITEMS := [
	"ORSO", "PANE", "MELA", "SOLE", "LUNA", "CASA", "PESCE", "FIORE",
	"STELLA", "ALBERO", "BARCA", "CUORE", "FUNGO", "PERA",
]
const MIN_PLAYERS := 1
const MAX_PLAYERS := 4
const MIN_PAIRS := 3
const MAX_PAIRS := 12
const LEVELS := [1, 2, 3]

## Ogni carta: {"item": "ORSO", "face": "pic"|"word", "up": bool, "matched_by": -1|giocatore}
var cards: Array[Dictionary] = []
var players: int = 2
var level: int = 1
var current: int = 0  # giocatore di turno (0..players-1)
var scores: Array[int] = []
var phase: Phase = Phase.PICK_FIRST
var picked: Array[int] = []  # indici delle carte girate in questo turno


## Nuova partita. rng con seed fisso nei test; items vuoto = scelti a caso da ITEMS.
func new_game(n_players: int, n_level: int, pairs: int, rng: RandomNumberGenerator = null, items: Array = []) -> void:
	players = clampi(n_players, MIN_PLAYERS, MAX_PLAYERS)
	level = n_level if LEVELS.has(n_level) else 1
	pairs = clampi(pairs, MIN_PAIRS, MAX_PAIRS)
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	var pool: Array = items.duplicate() if not items.is_empty() else ITEMS.duplicate()
	if items.is_empty():
		_shuffle(pool, rng)
	pool = pool.slice(0, pairs)
	cards.clear()
	for item: Variant in pool:
		for face in faces_for_level(level):
			cards.append({"item": str(item), "face": face, "up": false, "matched_by": -1})
	_shuffle(cards, rng)
	scores.clear()
	for i in players:
		scores.append(0)
	current = 0
	picked.clear()
	phase = Phase.PICK_FIRST


static func faces_for_level(lv: int) -> Array[String]:
	match lv:
		2:
			return ["word", "word"]
		3:
			return ["pic", "word"]
	return ["pic", "pic"]


func pairs_count() -> int:
	return cards.size() / 2


func can_flip(i: int) -> bool:
	return (phase == Phase.PICK_FIRST or phase == Phase.PICK_SECOND) and i >= 0 and i < cards.size() \
		and not cards[i]["up"] and int(cards[i]["matched_by"]) < 0


## Gira la carta i. Ritorna "" (non si può), "first", "match", "miss" o "over"
## (coppia trovata ed era l'ultima).
func flip(i: int) -> String:
	if not can_flip(i):
		return ""
	cards[i]["up"] = true
	picked.append(i)
	if picked.size() == 1:
		phase = Phase.PICK_SECOND
		return "first"
	var a: Dictionary = cards[picked[0]]
	var b: Dictionary = cards[picked[1]]
	if a["item"] == b["item"]:
		a["matched_by"] = current
		b["matched_by"] = current
		scores[current] += 1
		picked.clear()
		if matched_count() == pairs_count():
			phase = Phase.OVER
			return "over"
		phase = Phase.PICK_FIRST  # coppia trovata: gioca ancora
		return "match"
	phase = Phase.SHOWING
	return "miss"


## Dopo aver mostrato due carte diverse: si rigirano e tocca al giocatore dopo.
func hide_pair() -> void:
	if phase != Phase.SHOWING:
		return
	for i in picked:
		cards[i]["up"] = false
	picked.clear()
	current = (current + 1) % players
	phase = Phase.PICK_FIRST


func matched_count() -> int:
	var n := 0
	for c in cards:
		if int(c["matched_by"]) >= 0:
			n += 1
	return n / 2


## Indici dei giocatori con più punti (più di uno se pari).
func winners() -> Array[int]:
	var best := -1
	var out: Array[int] = []
	for i in scores.size():
		if scores[i] > best:
			best = scores[i]
			out = [i]
		elif scores[i] == best:
			out.append(i)
	return out


static func _shuffle(a: Array, rng: RandomNumberGenerator) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t
