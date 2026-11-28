# Guida: creare un gioco nuovo

## 1. Crealo dal modello

```sh
git switch -c gioco/<id>          # un ramo per gioco
./new_game.sh <id> "Titolo"       # es. ./new_game.sh bastone "Bastone"
./check.sh                        # deve essere già verde
```

Ottieni `games/<id>/` con un gioco funzionante (tocca il bersaglio) da trasformare:

```
games/<id>/
  game.json            descrizione, giocatori, capacità richieste
  <id>.tscn            scena principale
  <id>_game.gd         logica: extends BodyGame
  tests/<id>_test.gd   test headless
```

Il gioco compare da solo nel menu (`launcher/`): non c'è nessun elenco da aggiornare.

## 2. Descrivilo in `game.json`

```json
{
  "id": "bastone",
  "title": "Bastone",
  "description": "Una o due frasi: compaiono sulla scheda del menu.",
  "controls": "Come si gioca, in breve.",
  "scene": "bastone.tscn",
  "players": {"min": 1, "max": 2},
  "requires": ["pose"],
  "optional": ["hands"]
}
```

- `players.max` viene chiesto al tracker all'avvio del gioco: MediaPipe cerca solo
  quelle persone, e chi passa dietro non diventa un giocatore.
- `requires`: capacità senza cui il gioco non funziona. Il menu avvisa se il sensore
  collegato non le ha. Capacità: `pose` (scheletro), `hands` (dettaglio delle mani),
  `face`, `markers` (marker colorati), `effectors` (punti che toccano: mani o contatti).
- **Preferisci `effectors` a giunture specifiche** quando basta "toccare": così il
  gioco funziona anche con un LiDAR o un altro sensore senza scheletro.
- **Tavolo o pavimento** (`--table`, camera dall'alto): ogni mano è un punto che tocca e
  non c'è lo scheletro. Un gioco che usa gli effettori funziona da solo; i gesti col corpo
  (braccia alzate) lì non ci sono, quindi dai sempre anche un comando "a mano ferma"
  (`DwellTarget`) o un'azione dell'Input Map.
- **Mani e faccia** (`hands`, `face`): il tracker le calcola **solo mentre gira un gioco
  che le chiede** in `requires` o `optional` (costano CPU). Mettile in `optional` se il
  gioco funziona anche senza, in `requires` se no. Poi usa i gesti di `GestureController`
  (pugno, pizzico, bocca aperta, sorriso, testa girata/inclinata) o i valori di
  `BodyMetrics.hand_open` / `hand_pinch` / `face_value`.
- **Marker colorati**: un gioco che usa gli effettori li supporta già senza fare niente.
  Con `./tracker.sh --markers` il marker tenuto in mano prende il posto di quella mano
  (più preciso), e un marker senza persona vicina diventa un giocatore da solo con
  l'effettore `marker`. Chi lo tiene ha come id il colore (`red`, `blue`, `yellow`)
  invece di `p1`, `p2`: se il gioco usa i colori (es. squadre) metti `"optional":
  ["markers"]` e leggi `PlayerState.id` / `point("marker")`; se invece li *richiede*
  (`"requires": ["markers"]`), il menu avvisa quando il tracker gira senza marker.

## 3. Scrivi la logica

```gdscript
extends BodyGame

func _game_ready() -> void:      # al posto di _ready()
    ...
```

`BodyGame` legge `game.json`, manda la sessione al tracker, gestisce Esc (torna al menu)
e offre `manifest` e `missing_capabilities()`. Se ridefinisci `_ready()` o `_exit_tree()`
chiama `super()`.

Pezzi pronti in `core/`:

| Serve… | Usa |
|---|---|
| far toccare oggetti al corpo | `BodyColliders` nella scena + `collision_mask = BodyColliders.BODY_LAYER` sugli oggetti; `BodyColliders.owner_of(area)` dice chi ha toccato |
| giocare con una mano sola | `BodyColliders.play_part = "hand_r"` (con un sensore senza destra/sinistra, o per un giocatore fatto solo da un marker, valgono tutti gli effettori) + `BodyDebugDraw.dim_side = "l"` |
| un solo cursore alla volta (giochi a turni, tavolo con tante mani) | `BodyColliders.single_effector = true` |
| il braccio come bastone | `BodyColliders.forearms = true` (rettangoli sugli avambracci, con `velocity`) |
| un gesto come pulsante | `GestureController` (braccio alzato, braccia aperte, pugno, pizzico, bocca aperta, sorriso, testa girata/su/giù/inclinata…) → azione dell'Input Map |
| un "clic" tenendo ferma la mano | `DwellTarget` |
| misure del corpo | `BodyMetrics`: `arm_raised`, `torso_lean`, `arms_spread`, `arm_angle`, `effectors`, `hand_open`, `hand_pinch`, `face_value` (NAN se il dato manca); `BodyMetrics.Baseline` per accovacciarsi/saltare |
| vedere cosa vede il sensore | `BodyDebugDraw` (anche in trasparenza, con `modulate`) |
| una regolazione del gioco nel pannello delle azioni (F2), es. difficoltà | `ActionPanel.add_item(&"difficolta", "Difficoltà", valore, cambia, Callable(), self)` in `_game_ready()`: sparisce da sola quando il gioco si chiude |
| i dati grezzi | `BodyInput.get_players()`, `PlayerState.point("wrist_r")`, segnali `player_entered` / `player_lost` |

Regole:
- **Input solo da azioni dell'Input Map**, mai tasti cablati: aggiungile in `project.godot`.
- **Misure in proporzione allo schermo** (es. `get_viewport_rect().size.y * 0.08`), non
  in pixel: si proietta a risoluzioni diverse.
- **Colori**: evita rosso, blu e giallo saturi (sono i colori dei marker).
- Niente `class_name` nei giochi (evita conflitti tra giochi); le classi condivise vanno in `core/`.
- Se un pezzo serve a più giochi, spostalo in `core/` con il suo test in `tests/`.

## 4. Testalo

Il test del modello mostra lo schema: si mandano pacchetti finti a `BodyInput` e si
controlla lo stato del gioco. Note:
- con `godot -s` gli autoload non esistono in compilazione: le classi che usano
  `BodyInput` (`BodyColliders`, `GestureController`, il tuo gioco…) si caricano con
  `load()` invece di citarle per nome;
- la viewport headless è 64×64: posizioni e misure in proporzione;
- `tests/game_framework_test.gd` controlla da solo che ogni gioco abbia `game.json`
  valido, una scena che estende `BodyGame` e almeno un test.

## 5. Provalo

```sh
./play_body.sh --debug                         # menu + camera
./play_body.sh res://games/<id>/<id>.tscn      # direttamente il gioco
./play.sh res://games/<id>/<id>.tscn           # senza camera: il mouse simula una persona
./tracker.sh --synthetic 2                     # (altro terminale) persone finte
./tracker.sh --synthetic 1 --synthetic-kind contacts   # come un LiDAR: solo punti di contatto
./play_body.sh --markers --debug               # con i marker colorati in mano (F3 in gioco: debug)
```

## 6. Chiudi

`./check.sh` verde, commit sul ramo `gioco/<id>`, poi merge in `main`.
