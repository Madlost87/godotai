class_name AppSettings
extends RefCounted
## Preferenze dell'installazione che restano tra un avvio e l'altro (es. la camera scelta
## nel pannello delle azioni), in user://settings.cfg. Sezione + chiave, come ConfigFile.
## I test usano un altro file impostando AppSettings.path.

static var path: String = "user://settings.cfg"


static func get_value(section: String, key: String, default: Variant = null) -> Variant:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return default
	return cfg.get_value(section, key, default)


static func set_value(section: String, key: String, value: Variant) -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)  # se non c'è ancora, si parte vuoti
	cfg.set_value(section, key, value)
	var err := cfg.save(path)
	if err != OK:
		push_warning("AppSettings: impossibile salvare %s (%s)" % [path, error_string(err)])
