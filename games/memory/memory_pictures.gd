extends RefCounted
## Disegni delle carte del Memory, solo con forme semplici (niente immagini).
## draw(ci, item, centro, s, sfondo): s è il "raggio" del disegno in pixel; le coordinate
## qui sotto vanno da -1 a 1. Colori tenui: niente rosso, blu o giallo saturi (marker).

const BROWN := Color(0.55, 0.38, 0.26)
const DARK := Color(0.22, 0.2, 0.2)
const LEAF := Color(0.45, 0.72, 0.42)
const WOOD := Color(0.5, 0.34, 0.22)


const DRAWN := ["ORSO", "PANE", "MELA", "SOLE", "LUNA", "CASA", "PESCE", "FIORE",
	"STELLA", "ALBERO", "BARCA", "CUORE", "FUNGO", "PERA"]


static func has_picture(item: String) -> bool:
	return DRAWN.has(item)


static func draw(ci: CanvasItem, item: String, c: Vector2, s: float, bg: Color) -> void:
	match item:
		"ORSO": _orso(ci, c, s)
		"PANE": _pane(ci, c, s)
		"MELA": _mela(ci, c, s)
		"SOLE": _sole(ci, c, s)
		"LUNA": _luna(ci, c, s, bg)
		"CASA": _casa(ci, c, s)
		"PESCE": _pesce(ci, c, s)
		"FIORE": _fiore(ci, c, s)
		"STELLA": _stella(ci, c, s)
		"ALBERO": _albero(ci, c, s)
		"BARCA": _barca(ci, c, s)
		"CUORE": _cuore(ci, c, s)
		"FUNGO": _fungo(ci, c, s)
		"PERA": _pera(ci, c, s)
		_:
			ci.draw_circle(c, s * 0.5, DARK)


static func _p(c: Vector2, s: float, x: float, y: float) -> Vector2:
	return c + Vector2(x, y) * s


## Ellisse (o arco di ellisse da a0 ad a1) come lista di punti.
static func _ellipse(center: Vector2, rx: float, ry: float, a0: float = 0.0, a1: float = TAU, n: int = 32) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in n + 1:
		var a := lerpf(a0, a1, float(i) / n)
		pts.append(center + Vector2(cos(a) * rx, sin(a) * ry))
	if is_equal_approx(a1 - a0, TAU):
		pts.remove_at(pts.size() - 1)
	return pts


static func _poly(ci: CanvasItem, c: Vector2, s: float, xy: Array, col: Color) -> void:
	var pts := PackedVector2Array()
	for v: Vector2 in xy:
		pts.append(c + v * s)
	ci.draw_colored_polygon(pts, col)


static func _orso(ci: CanvasItem, c: Vector2, s: float) -> void:
	for x in [-0.5, 0.5]:
		ci.draw_circle(_p(c, s, x, -0.45), s * 0.26, BROWN)
		ci.draw_circle(_p(c, s, x, -0.45), s * 0.12, Color(0.85, 0.68, 0.55))
	ci.draw_circle(_p(c, s, 0, 0.1), s * 0.62, BROWN)
	ci.draw_circle(_p(c, s, 0, 0.3), s * 0.28, Color(0.88, 0.74, 0.58))
	ci.draw_circle(_p(c, s, 0, 0.2), s * 0.1, DARK)
	for x in [-0.23, 0.23]:
		ci.draw_circle(_p(c, s, x, -0.05), s * 0.07, DARK)


static func _pane(ci: CanvasItem, c: Vector2, s: float) -> void:
	var pts := _ellipse(_p(c, s, 0, 0.05), s * 0.85, s * 0.6, PI, TAU)
	pts.append(_p(c, s, 0.85, 0.45))
	pts.append(_p(c, s, -0.85, 0.45))
	ci.draw_colored_polygon(pts, Color(0.86, 0.62, 0.36))
	for x in [-0.45, 0.0, 0.45]:
		ci.draw_line(_p(c, s, x - 0.12, -0.25), _p(c, s, x + 0.12, 0.05), Color(0.65, 0.42, 0.22), s * 0.08, true)


static func _mela(ci: CanvasItem, c: Vector2, s: float) -> void:
	var col := Color(0.84, 0.42, 0.42)
	ci.draw_circle(_p(c, s, -0.22, 0.15), s * 0.5, col)
	ci.draw_circle(_p(c, s, 0.22, 0.15), s * 0.5, col)
	ci.draw_line(_p(c, s, 0, -0.3), _p(c, s, 0.08, -0.72), WOOD, s * 0.09, true)
	ci.draw_colored_polygon(_ellipse(_p(c, s, 0.3, -0.58), s * 0.22, s * 0.1), LEAF)


static func _sole(ci: CanvasItem, c: Vector2, s: float) -> void:
	var col := Color(1.0, 0.7, 0.35)
	for i in 8:
		var d := Vector2.RIGHT.rotated(i * TAU / 8.0)
		ci.draw_line(c + d * s * 0.6, c + d * s * 0.92, col, s * 0.1, true)
	ci.draw_circle(c, s * 0.48, col)


static func _luna(ci: CanvasItem, c: Vector2, s: float, bg: Color) -> void:
	ci.draw_circle(c, s * 0.7, Color(0.85, 0.83, 0.68))
	ci.draw_circle(_p(c, s, 0.35, -0.2), s * 0.6, bg)


static func _casa(ci: CanvasItem, c: Vector2, s: float) -> void:
	ci.draw_rect(Rect2(_p(c, s, -0.6, -0.05), Vector2(1.2, 0.8) * s), Color(0.92, 0.82, 0.66))
	_poly(ci, c, s, [Vector2(-0.82, 0.02), Vector2(0, -0.78), Vector2(0.82, 0.02)], Color(0.74, 0.44, 0.4))
	ci.draw_rect(Rect2(_p(c, s, -0.15, 0.3), Vector2(0.3, 0.45) * s), WOOD)
	ci.draw_rect(Rect2(_p(c, s, 0.25, 0.1), Vector2(0.24, 0.22) * s), Color(0.6, 0.8, 0.85))


static func _pesce(ci: CanvasItem, c: Vector2, s: float) -> void:
	var col := Color(0.95, 0.6, 0.42)
	_poly(ci, c, s, [Vector2(0.35, 0), Vector2(0.88, -0.42), Vector2(0.88, 0.42)], col)
	ci.draw_colored_polygon(_ellipse(_p(c, s, -0.12, 0), s * 0.6, s * 0.38), col)
	ci.draw_circle(_p(c, s, -0.42, -0.08), s * 0.08, DARK)


static func _fiore(ci: CanvasItem, c: Vector2, s: float) -> void:
	ci.draw_line(_p(c, s, 0, 0.1), _p(c, s, 0, 0.9), LEAF, s * 0.1, true)
	ci.draw_colored_polygon(_ellipse(_p(c, s, 0.22, 0.55), s * 0.22, s * 0.09), LEAF)
	var center := _p(c, s, 0, -0.2)
	for i in 5:
		ci.draw_circle(center + Vector2.UP.rotated(i * TAU / 5.0) * s * 0.33, s * 0.25, Color(0.93, 0.58, 0.8))
	ci.draw_circle(center, s * 0.18, Color(1.0, 0.75, 0.45))


static func _stella(ci: CanvasItem, c: Vector2, s: float) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var r := 0.88 if i % 2 == 0 else 0.38
		pts.append(c + Vector2.UP.rotated(i * TAU / 10.0) * r * s + Vector2(0, s * 0.06))
	ci.draw_colored_polygon(pts, Color(0.97, 0.84, 0.55))


static func _albero(ci: CanvasItem, c: Vector2, s: float) -> void:
	ci.draw_rect(Rect2(_p(c, s, -0.12, 0.15), Vector2(0.24, 0.72) * s), WOOD)
	for v: Vector2 in [Vector2(0, -0.4), Vector2(-0.32, -0.08), Vector2(0.32, -0.08)]:
		ci.draw_circle(_p(c, s, v.x, v.y), s * 0.4, LEAF)


static func _barca(ci: CanvasItem, c: Vector2, s: float) -> void:
	ci.draw_line(_p(c, s, 0, 0.35), _p(c, s, 0, -0.82), WOOD, s * 0.07, true)
	_poly(ci, c, s, [Vector2(0.07, -0.78), Vector2(0.07, 0.25), Vector2(0.7, 0.25)], Color(0.95, 0.95, 0.92))
	_poly(ci, c, s, [Vector2(-0.07, -0.55), Vector2(-0.07, 0.25), Vector2(-0.5, 0.25)], Color(0.85, 0.85, 0.82))
	_poly(ci, c, s, [Vector2(-0.85, 0.35), Vector2(0.85, 0.35), Vector2(0.58, 0.72), Vector2(-0.58, 0.72)], BROWN)


static func _cuore(ci: CanvasItem, c: Vector2, s: float) -> void:
	var pts := PackedVector2Array()
	for i in 48:
		var t := i * TAU / 48.0
		var x := 16.0 * pow(sin(t), 3)
		var y := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		pts.append(c + Vector2(x, -y - 2.0) / 17.0 * s * 0.88)
	ci.draw_colored_polygon(pts, Color(0.93, 0.5, 0.68))


static func _fungo(ci: CanvasItem, c: Vector2, s: float) -> void:
	ci.draw_rect(Rect2(_p(c, s, -0.18, -0.05), Vector2(0.36, 0.8) * s), Color(0.95, 0.9, 0.8))
	var cap := _ellipse(_p(c, s, 0, 0.0), s * 0.8, s * 0.65, PI, TAU)
	ci.draw_colored_polygon(cap, Color(0.82, 0.45, 0.4))
	for v: Vector2 in [Vector2(-0.4, -0.2), Vector2(0.05, -0.42), Vector2(0.42, -0.16)]:
		ci.draw_circle(_p(c, s, v.x, v.y), s * 0.1, Color(0.97, 0.95, 0.9))


static func _pera(ci: CanvasItem, c: Vector2, s: float) -> void:
	var col := Color(0.72, 0.84, 0.45)
	ci.draw_circle(_p(c, s, 0, 0.3), s * 0.48, col)
	ci.draw_circle(_p(c, s, 0, -0.2), s * 0.3, col)
	ci.draw_line(_p(c, s, 0, -0.45), _p(c, s, -0.06, -0.78), WOOD, s * 0.08, true)
