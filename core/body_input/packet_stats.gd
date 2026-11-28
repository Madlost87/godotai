class_name PacketStats
extends RefCounted
## Statistiche sui pacchetti in arrivo dal sensore, negli ultimi `window` secondi (per
## l'overlay di debug, docs/SPEC.md §6.2):
## - rate(): pacchetti al secondo che arrivano davvero a Godot;
## - age(): da quanto non arriva niente;
## - jitter(): quanto varia il tempo tra lo scatto del sensore (campo "t") e l'arrivo.
##   Gli orologi di tracker e Godot sono diversi, quindi non si misura il ritardo
##   assoluto ma il ritardo in più rispetto al pacchetto più veloce: è l'irregolarità
##   che, se grande, fa muovere il cursore a scatti.

var window: float = 2.0

var _arrivals: Array[float] = []
## arrivo − scatto (in un orologio misto: conta solo la variazione)
var _offsets: Array[float] = []
var _last: float = -1.0


func add(arrival: float, sample_t: float = NAN) -> void:
	_arrivals.append(arrival)
	_offsets.append(arrival - sample_t if not is_nan(sample_t) else NAN)
	_last = arrival
	while not _arrivals.is_empty() and arrival - _arrivals[0] > window:
		_arrivals.pop_front()
		_offsets.pop_front()


## Pacchetti al secondo nella finestra (0 se ne sono arrivati meno di due).
func rate() -> float:
	if _arrivals.size() < 2:
		return 0.0
	var span := _arrivals[-1] - _arrivals[0]
	return (_arrivals.size() - 1) / span if span > 0.0 else 0.0


## Secondi dall'ultimo pacchetto (INF se non ne è mai arrivato uno).
func age(now: float) -> float:
	return INF if _last < 0.0 else maxf(now - _last, 0.0)


## Ritardo in più del 90% dei pacchetti rispetto al più veloce, in secondi (NAN se i
## pacchetti non hanno l'istante di scatto).
func jitter() -> float:
	var valid: Array[float] = []
	for o in _offsets:
		if not is_nan(o):
			valid.append(o)
	if valid.size() < 2:
		return NAN
	valid.sort()
	var base := valid[0]
	return valid[int((valid.size() - 1) * 0.9)] - base


func reset() -> void:
	_arrivals.clear()
	_offsets.clear()
	_last = -1.0
