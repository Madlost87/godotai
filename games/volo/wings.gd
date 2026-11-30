extends RefCounted
## Lettura delle "ali" dalle braccia (punti della pose, in pixel dello schermo).
##
## - roll: inclinazione della linea tra i due polsi (radianti). Positivo = il polso che
##   sta a destra sullo schermo è più basso → si vira a destra. Si usa la posizione sullo
##   schermo, non le etichette sinistra/destra, così vale con e senza immagine specchiata.
## - lift: altezza media dei polsi rispetto alle spalle, in larghezze di spalle.
##   Positivo = braccia sopra le spalle (si sale), negativo = verso i fianchi (si scende).
## - open: braccia aperte (polsi lontani tra loro almeno open_span larghezze di spalle).
## Se mancano i polsi si usano i gomiti (più vicini alle spalle: soglie scalate).

const ELBOW_SCALE := 0.55  # gomito ≈ a metà braccio


## Ritorna {"ok", "open", "roll", "lift", "span", "left", "right", "shoulder_l", "shoulder_r"}.
## ok = false se mancano spalle o polsi/gomiti.
static func read(p: Object, open_span: float = 2.2) -> Dictionary:
	var out := {"ok": false, "open": false, "roll": 0.0, "lift": 0.0, "span": 0.0}
	if p == null or not (p.has_point(&"shoulder_l") and p.has_point(&"shoulder_r")):
		return out
	var a: Vector2
	var b: Vector2
	var scale := 1.0
	if p.has_point(&"wrist_l") and p.has_point(&"wrist_r"):
		a = p.point(&"wrist_l")
		b = p.point(&"wrist_r")
	elif p.has_point(&"elbow_l") and p.has_point(&"elbow_r"):
		a = p.point(&"elbow_l")
		b = p.point(&"elbow_r")
		scale = ELBOW_SCALE
	else:
		return out
	var sl: Vector2 = p.point(&"shoulder_l")
	var sr: Vector2 = p.point(&"shoulder_r")
	var sw := sl.distance_to(sr)
	if sw < 1.0:
		return out
	var left := a if a.x <= b.x else b
	var right := b if a.x <= b.x else a
	var shoulder_y := (sl.y + sr.y) * 0.5
	out["ok"] = true
	out["left"] = left
	out["right"] = right
	out["shoulder_l"] = sl if sl.x <= sr.x else sr
	out["shoulder_r"] = sr if sl.x <= sr.x else sl
	out["span"] = left.distance_to(right) / sw
	# span di riferimento con i gomiti: spalle + metà braccia
	out["open"] = out["span"] >= lerpf(1.0, open_span, scale)
	out["roll"] = atan2(right.y - left.y, right.x - left.x)
	out["lift"] = (shoulder_y - (left.y + right.y) * 0.5) / sw / scale
	return out


## Da un valore a un comando -1..1: zero entro `dead`, pieno da `full` in su.
static func axis(v: float, dead: float, full: float) -> float:
	var m := absf(v)
	if m <= dead:
		return 0.0
	return signf(v) * clampf((m - dead) / maxf(full - dead, 0.001), 0.0, 1.0)
