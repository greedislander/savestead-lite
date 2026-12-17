extends Node2D
## Sunny Vale — level 1: the playable world and its save glue.
##
## Open scenes/levels/level_1.tscn and read the tree. How each piece
## is saved (the parts worth copying):
## - Player, crates and cherries carry a SaveProperties child
##   (Player/SavePlayerPosition in actors/player.tscn; each crate and
##   cherry instance gets its own SaveCratePosition /
##   SaveCherryCollected right here in the level scene, with a unique
##   UUID): position for the player/crates, `visible` for cherries so
##   a collected cherry stays collected. That child node is the
##   whole setup — there is no per-object save code.
## - Gems, chest, door, gate and checkpoint are flags:
##   SaveManager.set_flag("gate_open", true). SaveFlagWatcher nodes
##   inside objects/gem.tscn / chest.tscn / tower_door.tscn /
##   castle_gate.tscn / checkpoint_flag.tscn react to those flags
##   (show/hide, portcullis, glow) with no polling code. The gem
##   flags keep their internal names lantern_1..5 so older saves
##   keep working; players only ever see "gems".
## - The checkpoint flag carries a SaveTrigger node (CHECKPOINT,
##   manual): crossing it calls trigger() and the run is saved.
## - Deaths are counted by the SaveDeathsCounter SaveFlagSetter
##   child on this root: _die() emits `died`, the node adds 1 to
##   the "deaths" counter flag. The other flag writes (gems, chest,
##   door, gate) stay in code below because they are conditional
##   gameplay (key in inventory, 3 gems), not plain events.
## - Health, cherries and inventory are custom data:
##   SaveManager.set_custom("player", {"health": 100, "coins": 0}).
##   ("coins" is the internal name for the cherry count, kept so the
##   editor Live tab path custom.player.coins stays stable.)
## - Live editing is an EDITOR feature, so there is deliberately no
##   in-game Live panel: run this demo from the editor, open the
##   Savestead panel's Live tab, and edit custom.player.health,
##   custom.player.coins, custom.inventory or flags.gate_open while
##   it plays — the HUD and world react immediately, and the next
##   save persists the edit.
## Screen flow (menu/slots/pause/settings/win), slots and settings
## live in scripts/game.gd; this script only talks to it by signals.

## Emitted on death; the SaveDeathsCounter SaveFlagSetter child
## in level_1.tscn listens (parent_signal = "died").
signal died
signal pause_requested
signal toast_requested(text: String, icon: String)
signal win_requested
signal quick_save_requested
signal quick_load_requested

const START_POS := Vector2(112, 624)
const CHECKPOINT_POS := Vector2(660, 624)
const CRATE_STARTS := [Vector2(320, 596), Vector2(512, 396), Vector2(1024, 396)]

## Set by game.gd before the level enters the tree.
var current_slot := 1
var is_lite := false
## game.gd flips this off while an overlay (pause/win/...) is open.
var playing := true

var health := 100
var cherries := 0
var _busy := false  # a death sequence is running
var _won := false
var _shake_until := 0.0

@onready var background: Node2D = $Background
@onready var player: Node2D = $Player
@onready var chest: Node2D = $Structures/Chest
@onready var door: Node2D = $Structures/TowerDoor
@onready var gate: Node2D = $Structures/CastleGate
@onready var checkpoint: Node2D = $Structures/CheckpointFlag
@onready var crates: Array = $Crates.get_children()
@onready var gem_nodes: Array = $Collectibles/Gems.get_children()
@onready var cherry_nodes: Array = $Collectibles/Cherries.get_children()
@onready var hud: Control = $UI/HUD
@onready var hurt_flash: ColorRect = $UI/HurtFlash



## The SaveManager autoload, looked up lazily instead of named directly:
## naming it would make this script fail to parse in a project where the
## Savestead plugin is not enabled yet (the autoload is registered on
## enable), flooding a first-time buyer's editor with parse errors before
## they have done anything. The lookup parses either way; _ready()
## reports one clear error if the plugin really is not enabled.
var _sm_cache: Node = null


func _sm() -> Node:
	if _sm_cache == null or not is_instance_valid(_sm_cache):
		_sm_cache = get_node_or_null("/root/SaveManager")
	return _sm_cache

func _ready() -> void:
	player.crates = crates
	hud.pause_pressed.connect(func() -> void: pause_requested.emit())
	if _sm() == null:
		return  # game.gd already reported the missing autoload clearly
	_sm().about_to_save.connect(_stamp_slot_summary)
	_sm().loaded.connect(func(_slot: int) -> void:
		_sync_from_custom()
		_sync_gem_counter()
		_won = _flag_true("gate_open")
		_refresh_hud())
	_sm().flag_changed.connect(func(_flag: String, _v: Variant) -> void:
		_refresh_hud())
	_sm().live_data_changed.connect(func(_path: String, _v: Variant) -> void:
		_sync_from_custom()
		_refresh_hud())
	_sync_from_custom()
	_refresh_hud()


## Fresh-run state, called by game.gd right after new_game().
func reset_for_new_game() -> void:
	health = 100
	cherries = 0
	_won = false
	_store_player()
	_sm().set_custom("inventory", [])
	player.position = START_POS
	player.vel_y = 0.0
	player.grounded = true
	for i in crates.size():
		crates[i].position = CRATE_STARTS[i]
	for cherry in cherry_nodes:
		cherry.visible = true
	_refresh_hud()


func summary_text() -> String:
	return "Sunny Vale — Cherries %d · Gems %d/%d · Gate %s" % [
		cherries, _gem_count(), gem_nodes.size(),
		"open" if _flag_true("gate_open") else "closed"]


func _stamp_slot_summary() -> void:
	_sm().set_slot_summary(summary_text())


# ------------------------------------------------------------------ state

## Exact-true only: a forged container flag must never read as true.
static func _is_true(v: Variant) -> bool:
	return typeof(v) == TYPE_BOOL and bool(v)


func _flag_true(flag: String) -> bool:
	return _is_true(_sm().get_flag(flag, false))


func _gem_count() -> int:
	var n := 0
	for i in gem_nodes.size():
		if _flag_true("lantern_%d" % (i + 1)):
			n += 1
	return n


## The gate's three gem sockets watch this counter (at_least 1/2/3).
func _sync_gem_counter() -> void:
	_sm().set_flag("stars_collected", _gem_count())


func _inventory() -> Array:
	var raw: Variant = _sm().get_custom("inventory", [])
	return raw.duplicate() if typeof(raw) == TYPE_ARRAY else []


## Health/cherries live in custom data so the editor Live tab can
## edit them by dotted path (custom.player.health) while playing.
func _sync_from_custom() -> void:
	var raw: Variant = _sm().get_custom("player", {})
	if typeof(raw) == TYPE_DICTIONARY:
		var p: Dictionary = raw
		if typeof(p.get("health")) in [TYPE_INT, TYPE_FLOAT]:
			health = clampi(int(p["health"]), 0, 100)
		if typeof(p.get("coins")) in [TYPE_INT, TYPE_FLOAT]:
			cherries = maxi(0, int(p["coins"]))


func _store_player() -> void:
	_sm().set_custom("player", {"health": health, "coins": cherries})


func _objective_text() -> String:
	if _flag_true("gate_open"):
		return "The castle gate is open — Sunny Vale is yours!"
	if _gem_count() >= 3 and _flag_true("door_open"):
		return "Open the castle gate  (E)"
	if not _flag_true("chest_open"):
		return "Find the treasure chest — it holds a key"
	if not _flag_true("door_open"):
		return "Unlock the tower door with the Brass Key  (E)"
	return "Collect 3 gems for the castle gate  (%d/3)" % mini(_gem_count(), 3)


func _refresh_hud() -> void:
	if not is_node_ready():
		return
	player.door_open = _flag_true("door_open")
	player.gate_open = _flag_true("gate_open")
	hud.set_values(health, cherries, _gem_count(), gem_nodes.size(),
		"Brass Key" in _inventory(), current_slot,
		"Lite" if is_lite else "Full")
	hud.set_objective(_objective_text())


func _burst(node_name: String, at: Vector2) -> void:
	var particles: CPUParticles2D = get_node("Effects/" + node_name)
	particles.position = at
	particles.restart()


func _toast(text: String, icon := "check") -> void:
	toast_requested.emit(text, icon)


# ------------------------------------------------------------------ play

func _process(delta: float) -> void:
	if playing and not _busy:
		player.step(delta)
		_check_pickups_and_hazards()
	# Gentle parallax: the backdrop drifts against the fox.
	background.position.x = -(player.position.x - 640.0) / 640.0 * 14.0
	# Screen shake (a persisted user setting) jitters the level only.
	if Time.get_ticks_msec() / 1000.0 < _shake_until \
			and bool(_sm().get_user_setting("demo_shake", true)):
		position = Vector2(randf_range(-5.0, 5.0), randf_range(-4.0, 4.0))
	else:
		position = Vector2.ZERO
	_update_prompts()


func _update_prompts() -> void:
	chest.get_node("Prompt").visible = playing and not _flag_true("chest_open") \
		and player.position.distance_to(chest.position) < 110.0
	door.get_node("Prompt").visible = playing and not _flag_true("door_open") \
		and player.position.distance_to(door.position) < 130.0
	gate.get_node("Prompt").visible = playing and not _flag_true("gate_open") \
		and player.position.distance_to(gate.position) < 170.0


func _check_pickups_and_hazards() -> void:
	var center := player.position + Vector2(0, -34)
	for i in gem_nodes.size():
		if not _flag_true("lantern_%d" % (i + 1)) \
				and center.distance_to(gem_nodes[i].position) < 46.0:
			_sm().set_flag("lantern_%d" % (i + 1), true)
			_sync_gem_counter()
			_burst("GemBurst", gem_nodes[i].position)
			hud.pulse_gems()
			_toast("Gem collected!  (%d / %d)" % [_gem_count(),
				gem_nodes.size()], "gem")
			_refresh_hud()
	for cherry in cherry_nodes:
		if cherry.visible and center.distance_to(cherry.position) < 40.0:
			cherry.visible = false  # SaveProperties remembers this.
			cherries += 5
			_store_player()
			_burst("PickupBurst", cherry.position)
			hud.pulse_cherries()
			_refresh_hud()
	_maybe_checkpoint()
	# Spikes and the chomping plant on the castle path.
	var now := Time.get_ticks_msec() / 1000.0
	if player.position.x > 850.0 and player.position.x < 942.0 \
			and player.position.y > 624.0 - 26.0 and now >= player.hurt_until:
		player.hurt_until = now + 1.0
		_shake_until = now + 0.3
		player.bounce()
		health = maxi(0, health - 10)
		_store_player()
		_burst("HurtBurst", center)
		_flash_hurt()
		_refresh_hud()
		if health <= 0:
			_die()
		else:
			_toast("Ouch — spikes!", "heart")


## Crossing the checkpoint flag fires its SaveTrigger node: the run
## is saved and the flag lights up (SaveFlagWatcher), once per save.
func _maybe_checkpoint() -> void:
	if _flag_true("checkpoint_reached") or player.position.x < CHECKPOINT_POS.x \
			or player.position.y < 624.0 - 40.0:
		return
	_sm().set_flag("checkpoint_reached", true)
	checkpoint.get_node("SaveCheckpointTrigger").trigger()
	_burst("ConfettiBurst", CHECKPOINT_POS + Vector2(0, -70))
	_toast("Checkpoint! Progress saved.", "check")
	_refresh_hud()


func _flash_hurt() -> void:
	hurt_flash.modulate.a = 0.32
	create_tween().tween_property(hurt_flash, "modulate:a", 0.0, 0.45)


## Death: respawn at the checkpoint (or the start) with hearts restored.
func _die() -> void:
	if _busy:
		return
	_busy = true
	died.emit()  # SaveDeathsCounter (SaveFlagSetter) counts it
	var raw_deaths: Variant = _sm().get_flag("deaths", 0)
	var deaths := int(raw_deaths) if typeof(raw_deaths) in [TYPE_INT, TYPE_FLOAT] else 0
	health = 50
	_store_player()
	await get_tree().create_timer(0.35).timeout
	player.position = CHECKPOINT_POS if _flag_true("checkpoint_reached") else START_POS
	player.vel_y = 0.0
	player.grounded = true
	_refresh_hud()
	_busy = false
	_toast("The spikes got you (deaths: %d). Hearts restored." % deaths, "heart")


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_SPACE, KEY_W, KEY_UP:
			if playing:
				player.queue_jump()
		KEY_ESCAPE:
			if playing:
				get_viewport().set_input_as_handled()
				pause_requested.emit()
		KEY_E:
			if playing and not _busy:
				interact()
		KEY_F5:
			if playing:
				quick_save_requested.emit()
		KEY_F9:
			if playing:
				quick_load_requested.emit()


func interact() -> void:
	if player.position.distance_to(chest.position) < 110.0:
		if _flag_true("chest_open"):
			_toast("The treasure chest is empty. The Brass Key is yours.", "key")
		else:
			_sm().set_flag("chest_open", true)
			var inv := _inventory()
			inv.append("Brass Key")
			_sm().set_custom("inventory", inv)
			cherries += 25
			_store_player()
			_burst("ConfettiBurst", chest.position + Vector2(0, -50))
			_toast("Treasure chest opened: Brass Key + 25 cherries!", "key")
			_refresh_hud()
	elif player.position.distance_to(door.position) < 120.0:
		if _flag_true("door_open"):
			_toast("The tower door stands open.", "key")
		elif "Brass Key" in _inventory():
			_sm().set_flag("door_open", true)
			_burst("PickupBurst", door.position + Vector2(0, -60))
			_toast("The Brass Key turns. Door open!", "key")
			_refresh_hud()
		else:
			_toast("Locked. Something in Sunny Vale must hold a key…", "key")
	elif player.position.distance_to(gate.position) < 140.0:
		if _flag_true("gate_open"):
			_toast("The castle gate stands open. The gem glows above it.", "gem")
		elif _gem_count() >= 3:
			_sm().set_flag("gate_open", true)
			_sm().unlock("gate_opener")
			_burst("ConfettiBurst", gate.position + Vector2(0, -130))
			_refresh_hud()
			if not _won:
				_won = true
				win_requested.emit()
		else:
			_toast("The castle gate needs 3 gems (of 5). You have %d."
				% _gem_count(), "gem")
	else:
		_toast("Run to the chest, tower door or castle gate, then press E.", "check")
