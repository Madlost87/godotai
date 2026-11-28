extends CanvasLayer
## Autoload "ActionPanel": pannello delle azioni sopra qualsiasi scena (docs/SPEC.md §6.2.1).
## Si apre e si chiude con l'azione toggle_action_panel (F2); mentre è aperto il gioco è
## in pausa. Si usa con ui_up/ui_down (scegli), ui_left/ui_right (cambia), ui_accept
## (conferma), ui_cancel o game_exit (chiudi), oppure col mouse.
##
## Voci di base: camera (quella del portatile o una USB: la scelta si manda al tracker e
## si ricorda per nome in AppSettings), schermo intero, monitor, pannello di debug, torna
## al menu, esci, chiudi.
##
## I giochi possono aggiungere le loro voci (es. difficoltà) e spariscono da sole quando
## il gioco si chiude:
##   ActionPanel.add_item(&"difficolta", "Difficoltà", func() -> String: return nomi[livello],
##       func(dir: int) -> void: livello = clampi(livello + dir, 0, 2), Callable(), self)

const ACTION := &"toggle_action_panel"
const LAUNCHER := "res://launcher/launcher.tscn"
const BG := Color(0.0, 0.0, 0.0, 0.6)
const BOX := Color(0.11, 0.13, 0.17, 0.97)
const SELECTED := Color(0.22, 0.42, 0.5)
const TEXT := Color(0.92, 0.95, 1.0)
const DIM := Color(0.65, 0.7, 0.78)
const WARN := Color(1.0, 0.65, 0.35)
## Voci di sistema: restano in fondo, le altre (anche dei giochi) si inseriscono prima.
const SYSTEM_ITEMS: Array[StringName] = [&"menu", &"quit", &"close"]

## Voci: {id, label, value: Callable() -> String, change: Callable(dir), activate: Callable(), owner}
var items: Array[Dictionary] = []
var selected: int = 0

var _was_paused := false
var _canvas: Node2D
var _row_rects: Array[Rect2] = []  # per il mouse: riga intera
var _arrow_rects: Array[Array] = []  # per il mouse: [freccia sinistra, freccia destra] per riga
## Camera scelta nel pannello ma non ancora confermata (indice /dev/videoN), -1 = nessuna.
var camera_pending: int = -1
## Camera chiesta al tracker, in attesa che lo stato la confermi.
var camera_requested: int = -1
var _camera_restored := false


func _ready() -> void:
	layer = 110
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_canvas = Node2D.new()
	_canvas.name = "Panel"
	_canvas.draw.connect(_draw_panel)
	add_child(_canvas)
	_add_builtin_items()
	BodyInput.tracker_status_changed.connect(_on_tracker_status)


# --- API per i giochi ------------------------------------------------------------------

## Aggiunge (o sostituisce) una voce. `value` restituisce il testo a destra; `change(dir)`
## con dir = -1 / +1 per le frecce; `activate()` per Invio o il clic. Con `owner` la voce
## sparisce quando quel nodo esce dall'albero.
func add_item(id: StringName, label: String, value := Callable(), change := Callable(),
		activate := Callable(), owner: Node = null) -> void:
	remove_item(id)
	var item := {"id": id, "label": label, "value": value, "change": change, "activate": activate, "owner": owner}
	var at := items.size()
	if not SYSTEM_ITEMS.has(id):
		for i in items.size():
			if SYSTEM_ITEMS.has(items[i]["id"]):
				at = i
				break
	items.insert(at, item)
	if owner != null:
		# una funzione nuova per ogni voce: con .bind() Godot vedrebbe "già collegato"
		# dalla seconda voce dello stesso nodo in poi
		owner.tree_exiting.connect(func() -> void: remove_item(id), CONNECT_ONE_SHOT)


func remove_item(id: StringName) -> void:
	for i in items.size():
		if items[i]["id"] == id:
			items.remove_at(i)
			selected = clampi(selected, 0, maxi(items.size() - 1, 0))
			return


func has_item(id: StringName) -> bool:
	return items.any(func(it: Dictionary) -> bool: return it["id"] == id)


func item_value(id: StringName) -> String:
	for it in items:
		if it["id"] == id:
			return (it["value"] as Callable).call() if (it["value"] as Callable).is_valid() else ""
	return ""


func open() -> void:
	if visible:
		return
	_was_paused = get_tree().paused
	get_tree().paused = true
	visible = true
	camera_pending = -1


func close() -> void:
	if not visible:
		return
	visible = false
	get_tree().paused = _was_paused


func toggle() -> void:
	if visible:
		close()
	else:
		open()


## Esegue la voce `id` (come Invio) o la cambia (dir ≠ 0, come le frecce).
func use_item(id: StringName, dir: int = 0) -> void:
	for i in items.size():
		if items[i]["id"] == id:
			selected = i
			_use(items[i], dir)
			return


# --- Input -------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if event.is_action_pressed(ACTION):
		toggle()
		get_viewport().set_input_as_handled()
		return
	if not visible or items.is_empty():
		return
	if event.is_action_pressed(&"ui_up", true):
		selected = (selected - 1 + items.size()) % items.size()
	elif event.is_action_pressed(&"ui_down", true):
		selected = (selected + 1) % items.size()
	elif event.is_action_pressed(&"ui_left", true):
		_use(items[selected], -1)
	elif event.is_action_pressed(&"ui_right", true):
		_use(items[selected], 1)
	elif event.is_action_pressed(&"ui_accept"):
		_use(items[selected], 0)
	elif event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"game_exit"):
		close()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_click(event.position)
	elif not (event is InputEventKey or event is InputEventMouseButton):
		return
	get_viewport().set_input_as_handled()  # a pannello aperto il gioco non riceve tasti


func _use(item: Dictionary, dir: int) -> void:
	var change: Callable = item["change"]
	var activate: Callable = item["activate"]
	if dir != 0 and change.is_valid():
		change.call(dir)
	elif dir == 0 and activate.is_valid():
		activate.call()
	elif dir == 0 and change.is_valid():
		change.call(1)


func _click(pos: Vector2) -> void:
	for i in _row_rects.size():
		if not _row_rects[i].has_point(pos) or i >= items.size():
			continue
		selected = i
		var arrows: Array = _arrow_rects[i]
		if not arrows.is_empty() and (arrows[0] as Rect2).has_point(pos):
			_use(items[i], -1)
		elif not arrows.is_empty() and (arrows[1] as Rect2).has_point(pos):
			_use(items[i], 1)
		else:
			_use(items[i], 0)
		return


# --- Voci di base ------------------------------------------------------------------------

func _add_builtin_items() -> void:
	add_item(&"camera", "Camera", _camera_value, _camera_change, _camera_apply)
	add_item(&"fullscreen", "Schermo intero (F11)", func() -> String: return "sì" if Display.is_fullscreen() else "no",
		func(_d: int) -> void: Display.set_fullscreen(not Display.is_fullscreen()))
	add_item(&"screen", "Monitor", _screen_value, _screen_change)
	add_item(&"debug", "Pannello di debug (F3)", func() -> String: return "sì" if DebugOverlay.visible else "no",
		func(_d: int) -> void: DebugOverlay.toggle())
	add_item(&"menu", "Torna al menu dei giochi", Callable(), Callable(), _go_to_menu)
	add_item(&"quit", "Esci dal programma", Callable(), Callable(), func() -> void: get_tree().quit())
	add_item(&"close", "Chiudi il pannello (F2 / Esc)", Callable(), Callable(), close)


func _go_to_menu() -> void:
	close()
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path != LAUNCHER:
		get_tree().change_scene_to_file.call_deferred(LAUNCHER)


func _screen_value() -> String:
	if DisplayServer.get_name() == "headless":
		return "—"
	return "%d di %d" % [DisplayServer.window_get_current_screen() + 1, DisplayServer.get_screen_count()]


func _screen_change(dir: int) -> void:
	var n := DisplayServer.get_screen_count()
	if n > 1:
		Display.move_to_screen((DisplayServer.window_get_current_screen() + dir + n) % n)


## Camere collegate secondo il tracker: [{index, name}].
func cameras() -> Array:
	var devs: Variant = BodyInput.tracker_status.get("devices", [])
	return devs if devs is Array else []


func current_camera() -> int:
	var d: Variant = BodyInput.tracker_status.get("device")
	return int(d) if (d is float or d is int) else -1


func _camera_name(index: int) -> String:
	for c: Variant in cameras():
		if c is Dictionary and int(c.get("index", -1)) == index:
			return str(c.get("name", "?"))
	return "/dev/video%d" % index


func _camera_value() -> String:
	if BodyInput.tracker_status.is_empty() or BodyInput.source_name() != "UDP":
		return "nessun tracker collegato"
	if str(BodyInput.tracker_status.get("source", "")) != "camera":
		return "il sensore non è una camera"
	var cams := cameras()
	if camera_requested >= 0 and camera_requested != current_camera():
		return "passo a %s…" % _camera_name(camera_requested)
	var shown := camera_pending if camera_pending >= 0 else current_camera()
	var pos := 0
	for i in cams.size():
		if int(cams[i].get("index", -1)) == shown:
			pos = i + 1
	var text := "%s (%d/%d)" % [_camera_name(shown), pos, cams.size()]
	if camera_pending >= 0 and camera_pending != current_camera():
		text += "  ·  Invio"
	return text


func _camera_change(dir: int) -> void:
	var cams := cameras()
	if cams.is_empty():
		return
	var shown := camera_pending if camera_pending >= 0 else current_camera()
	var i := 0
	for k in cams.size():
		if int(cams[k].get("index", -1)) == shown:
			i = k
	camera_pending = int(cams[(i + dir + cams.size()) % cams.size()].get("index", 0))


func _camera_apply() -> void:
	if camera_pending < 0 or camera_pending == current_camera():
		_camera_change(1)  # col clic: scorre le camere; Invio poi conferma
		return
	use_camera(camera_pending)


## Passa alla camera /dev/video<index> e la ricorda (per nome) per i prossimi avvii.
func use_camera(index: int) -> void:
	camera_requested = index
	camera_pending = -1
	BodyInput.set_camera(index)
	AppSettings.set_value("camera", "name", _camera_name(index))
	AppSettings.set_value("camera", "index", index)


## Al primo stato del tracker rimette la camera scelta l'ultima volta, se è collegata.
func _on_tracker_status(status: Dictionary) -> void:
	if camera_requested >= 0 and current_camera() == camera_requested:
		camera_requested = -1
	if str(status.get("error", "")) != "":
		camera_requested = -1
	if _camera_restored or str(status.get("source", "")) != "camera":
		return
	_camera_restored = true
	var saved: Variant = AppSettings.get_value("camera", "name")
	if saved == null or _camera_name(current_camera()) == str(saved):
		return
	for c: Variant in cameras():
		if c is Dictionary and str(c.get("name", "")) == str(saved):
			camera_requested = int(c.get("index", -1))
			BodyInput.set_camera(camera_requested)
			return


# --- Disegno -----------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if visible:
		_canvas.queue_redraw()


func _draw_panel() -> void:
	var vp := _canvas.get_viewport_rect().size
	var font := ThemeDB.fallback_font
	var fs := maxi(int(vp.y * 0.03), 8)
	var lh := fs * 1.9
	var pad := fs * 1.0
	_canvas.draw_rect(Rect2(Vector2.ZERO, vp), BG)
	var footer := _footer_lines()
	var w := minf(vp.x - vp.y * 0.06, maxf(vp.y * 1.1, vp.x * 0.55))
	var h := pad * 2.0 + fs * 2.2 + lh * items.size() + fs * 1.5 * footer.size() + pad * 0.5
	var box := Rect2((vp - Vector2(w, h)) / 2.0, Vector2(w, h))
	_canvas.draw_rect(box, BOX)
	var x0 := box.position.x + pad
	var x1 := box.end.x - pad
	_canvas.draw_string(font, Vector2(x0, box.position.y + pad + fs), "AZIONI", HORIZONTAL_ALIGNMENT_LEFT, -1, int(fs * 1.2), TEXT)
	_row_rects.clear()
	_arrow_rects.clear()
	var y := box.position.y + pad + fs * 2.2
	for i in items.size():
		var it := items[i]
		var row := Rect2(box.position.x, y, w, lh)
		_row_rects.append(row)
		if i == selected:
			_canvas.draw_rect(row, SELECTED)
		var base := y + lh * 0.5 + fs * 0.35
		_canvas.draw_string(font, Vector2(x0, base), it["label"], HORIZONTAL_ALIGNMENT_LEFT, w * 0.45, fs, TEXT)
		var arrows: Array = []
		var value_fn: Callable = it["value"]
		if value_fn.is_valid():
			var value: String = value_fn.call()
			var has_change := (it["change"] as Callable).is_valid()
			var vw := w * 0.5 - pad
			var vx := x1 - vw
			if has_change:
				var aw := fs * 1.4
				arrows = [Rect2(vx, y, aw, lh), Rect2(x1 - aw, y, aw, lh)]
				_canvas.draw_string(font, Vector2(vx, base), "<", HORIZONTAL_ALIGNMENT_CENTER, aw, fs, DIM)
				_canvas.draw_string(font, Vector2(x1 - aw, base), ">", HORIZONTAL_ALIGNMENT_CENTER, aw, fs, DIM)
				vx += aw
				vw -= aw * 2.0
			_canvas.draw_string(font, Vector2(vx, base), value, HORIZONTAL_ALIGNMENT_CENTER, vw, fs, TEXT)
		_arrow_rects.append(arrows)
		y += lh
	y += fs * 0.5
	for line: Array in footer:
		y += fs * 1.5
		_canvas.draw_string(font, Vector2(x0, y), line[0], HORIZONTAL_ALIGNMENT_LEFT, w - pad * 2.0, int(fs * 0.8), line[1])


## Righe in fondo al pannello: stato del tracker, errori, tasti.
func _footer_lines() -> Array:
	var out: Array = []
	var st := BodyInput.tracker_status
	if st.is_empty():
		out.append(["Tracker: nessuno stato ricevuto (sorgente: %s)" % BodyInput.source_name(), DIM])
	else:
		var size: Variant = st.get("size")
		var size_text := "%d×%d" % [int(size[0]), int(size[1])] if size is Array and size.size() == 2 else "—"
		var running: Variant = st.get("running", [])
		out.append(["Tracker: %s, immagine %s  ·  attivi: %s" % [
			str(st.get("source", "?")), size_text, ", ".join(PackedStringArray(running)) if running is Array else "—"], DIM])
		if str(st.get("error", "")) != "":
			out.append([str(st["error"]), WARN])
	out.append(["↑↓ scegli  ·  ←→ cambia  ·  Invio conferma  ·  Esc o F2 chiude  ·  il gioco è in pausa", DIM])
	return out
