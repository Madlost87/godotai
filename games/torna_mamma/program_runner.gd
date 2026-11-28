extends RefCounted
## Regole di "Torna dalla mamma", senza grafica (testabili da sole).
##
## Un livello è una griglia di caratteri (levels.json → "map"):
##   S partenza del piccolo   M la mamma   . prato   * fiore (da raccogliere, facoltativo)
##   B cespuglio: non si passa e non si salta
##   W ruscello, R sasso: non ci si cammina, ma si saltano con la carezza
## I simboli dello zaino ("program") vengono eseguiti in ordine:
##   right / up / down / left  → un passo in quella direzione (cibo con la freccia)
##   jump                      → salto di due caselle nella direzione in cui guarda (carezza)
## Appena arriva dalla mamma ha vinto (i simboli dopo non servono).

const MOVES := {
	"right": Vector2i(1, 0), "left": Vector2i(-1, 0), "up": Vector2i(0, -1), "down": Vector2i(0, 1),
}
const SYMBOLS := ["right", "up", "down", "left", "jump"]
const WALKABLE := [".", "S", "M", "*"]
const JUMPABLE := [".", "S", "M", "*", "W", "R"]

var rows: PackedStringArray = []
var size := Vector2i.ZERO
var start := Vector2i.ZERO
var mother := Vector2i.ZERO


func load_map(map: Array) -> String:
	rows = PackedStringArray()
	for r: Variant in map:
		rows.append(str(r))
	if rows.is_empty():
		return "mappa vuota"
	size = Vector2i(rows[0].length(), rows.size())
	var found_s := false
	var found_m := false
	for y in rows.size():
		if rows[y].length() != size.x:
			return "le righe della mappa devono avere la stessa lunghezza"
		for x in size.x:
			var c := rows[y][x]
			if c == "S":
				start = Vector2i(x, y)
				found_s = true
			elif c == "M":
				mother = Vector2i(x, y)
				found_m = true
			elif not ".*BWR".contains(c):
				return "carattere sconosciuto '%s' nella mappa" % c
	if not found_s or not found_m:
		return "nella mappa servono S (piccolo) e M (mamma)"
	return ""


func cell(p: Vector2i) -> String:
	if p.x < 0 or p.y < 0 or p.x >= size.x or p.y >= size.y:
		return ""  # fuori dal prato
	return rows[p.y][p.x]


## Esegue lo zaino. Restituisce {"steps": [...], "ok": bool, "fail_step": int, "reason": String,
## "flowers": int}. Ogni passo: {"index", "symbol", "from", "to", "facing", "kind"}, kind =
## "move", "jump" o "bump" (il piccolo prova ma non può: si ferma lì). reason se fallisce:
## "cespuglio", "ruscello", "sasso", "bordo", "lontano" (zaino finito prima della mamma).
func run(program: Array) -> Dictionary:
	var pos := start
	var facing := Vector2i(1, 0)
	var steps: Array = []
	var flowers := {}
	for i in program.size():
		var sym := str(program[i])
		var target := pos
		var kind := "move"
		if MOVES.has(sym):
			facing = MOVES[sym]
			target = pos + facing
			if not WALKABLE.has(cell(target)):
				steps.append({"index": i, "symbol": sym, "from": pos, "to": pos, "facing": facing, "kind": "bump"})
				return {"steps": steps, "ok": false, "fail_step": i, "reason": _reason(cell(target)), "flowers": flowers.size()}
		elif sym == "jump":
			kind = "jump"
			target = pos + facing * 2
			var over := cell(pos + facing)
			if not JUMPABLE.has(over) or not WALKABLE.has(cell(target)):
				steps.append({"index": i, "symbol": sym, "from": pos, "to": pos, "facing": facing, "kind": "bump"})
				var why := over if not JUMPABLE.has(over) else cell(target)
				return {"steps": steps, "ok": false, "fail_step": i, "reason": _reason(why), "flowers": flowers.size()}
		else:
			continue  # simbolo sconosciuto: ignorato
		steps.append({"index": i, "symbol": sym, "from": pos, "to": target, "facing": facing, "kind": kind})
		pos = target
		if cell(pos) == "*":
			flowers[pos] = true
		if pos == mother:
			return {"steps": steps, "ok": true, "fail_step": -1, "reason": "", "flowers": flowers.size()}
	return {"steps": steps, "ok": false, "fail_step": program.size(), "reason": "lontano", "flowers": flowers.size()}


static func _reason(c: String) -> String:
	match c:
		"B":
			return "cespuglio"
		"W":
			return "ruscello"
		"R":
			return "sasso"
		"":
			return "bordo"
	return "bordo"
