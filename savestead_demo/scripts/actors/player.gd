extends Node2D
## The fox hero: movement, jumping and squash/stretch visuals.
##
## Open scenes/actors/player.tscn: the Visual wrapper carries the
## authored base scale for the pixel art (2x), and squash tweens only
## the inner Sprite back to Vector2.ONE — so the fox always returns
## to exactly its authored size after a jump or landing.
## Saving the position is the SavePlayerPosition child in that scene
## (a SaveProperties node); there is no save code here. The level
## (scripts/levels/level_1.gd) owns crates, hazards and pickups and
## calls step() each frame while playing.

const RUN_SPEED := 305.0
const GRAVITY := 1850.0
const JUMP_VELOCITY := 735.0
const GROUND_Y := 624.0
## Grass ledges + stone blocks the fox can stand on (see Terrain).
const SOLIDS: Array[Rect2] = [
	Rect2(160, 512, 256, 64), Rect2(448, 424, 256, 64),
	Rect2(192, 336, 192, 64), Rect2(448, 248, 192, 64),
	Rect2(768, 512, 192, 64), Rect2(960, 424, 192, 64),
	Rect2(20, 528, 76, 96), Rect2(1064, 544, 76, 80)]

var vel_y := 0.0
var grounded := true
var facing := 1.0
var coyote := 0.0
var jump_buffer := 0.0
var hurt_until := 0.0
## Set by the level: crates to push, and whether the door/gate are open.
var crates: Array = []
var door_open := false
var gate_open := false

var _squash: Tween

@onready var visual: Node2D = $Visual
@onready var sprite: AnimatedSprite2D = $Visual/Sprite
@onready var dust: CPUParticles2D = $RunDust


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and not event.pressed \
			and event.keycode in [KEY_SPACE, KEY_W, KEY_UP] and vel_y < -260.0:
		vel_y = -260.0  # variable jump height


## One movement step. The level calls this while playing; the debug
## test hook calls it directly to simulate running and jumping.
func step(delta: float) -> void:
	delta = minf(delta, 0.033)
	var dir_x := 0.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		dir_x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		dir_x += 1.0
	if dir_x != 0.0:
		facing = sign(dir_x)
	jump_buffer = maxf(0.0, jump_buffer - delta)
	coyote = maxf(0.0, coyote - delta)
	if jump_buffer > 0.0 and (grounded or coyote > 0.0):
		vel_y = -JUMP_VELOCITY
		grounded = false
		coyote = 0.0
		jump_buffer = 0.0
		_stretch(Vector2(0.86, 1.16))
	vel_y = minf(vel_y + GRAVITY * delta, 980.0)
	var dx := dir_x * RUN_SPEED * delta
	if dx != 0.0:
		var next_x := clampf(position.x + dx, 34.0, 1246.0)
		if grounded:
			next_x = _push_crates(next_x, dx)
		if _wall_blocks(position.x, next_x, position.y):
			next_x = position.x
		position.x = next_x
	var prev_feet := position.y
	var was_grounded := grounded
	position.y += vel_y * delta
	grounded = false
	if vel_y >= 0.0:
		var support := _support_top(position.x, prev_feet, position.y)
		if support >= 0.0:
			position.y = support
			vel_y = 0.0
			grounded = true
	if position.y > GROUND_Y:
		position.y = GROUND_Y
		vel_y = 0.0
		grounded = true
	if grounded and not was_grounded:
		_stretch(Vector2(1.18, 0.82))  # landing squash
	elif was_grounded and not grounded and vel_y >= 0.0:
		coyote = 0.10
	_update_visual(dir_x != 0.0)
	_settle_crates(delta)


func queue_jump() -> void:
	jump_buffer = 0.12


func bounce() -> void:
	vel_y = -430.0
	grounded = false




func _update_visual(moving: bool) -> void:
	sprite.flip_h = facing < 0.0
	var hurt := Time.get_ticks_msec() / 1000.0 < hurt_until - 0.55
	var anim := "idle"
	if hurt:
		anim = "hit"
	elif not grounded:
		anim = "jump"
	elif moving:
		anim = "walk"
	if sprite.animation != anim:
		sprite.play(anim)
	dust.emitting = moving and grounded


## Squash/stretch around the authored size: the Visual wrapper keeps
## the base scale, the inner Sprite tweens back to exactly ONE.
func _stretch(to: Vector2) -> void:
	if _squash != null and _squash.is_valid():
		_squash.kill()
	sprite.scale = to
	_squash = create_tween()
	_squash.tween_property(sprite, "scale", Vector2.ONE, 0.22) \
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


func _push_crates(next_x: float, dx: float) -> float:
	for crate in crates:
		var crate_rect := Rect2(crate.position - Vector2(28, 28), Vector2(56, 56))
		var player_rect := Rect2(Vector2(next_x - 18, position.y - 62), Vector2(36, 62))
		if crate_rect.intersects(player_rect) \
				and sign(crate.position.x - position.x) == sign(dx):
			var target_x: float = crate.position.x + (next_x - position.x)
			if _crate_can_move(crate, target_x):
				crate.position.x = target_x
			else:
				next_x = position.x
	return next_x


func _crate_can_move(crate: Node2D, target_x: float) -> bool:
	if target_x < 40.0 or target_x > 1240.0:
		return false
	var bottom := crate.position.y + 28.0
	if bottom > GROUND_Y - 4.0:
		if target_x > 668.0 and target_x < 804.0 and not door_open:
			return false
		if target_x > 1108.0 and not gate_open:
			return false
	elif target_x > 668.0 and target_x < 804.0:
		return false
	for other in crates:
		if other != crate and absf(target_x - other.position.x) < 58.0 \
				and absf(crate.position.y - other.position.y) < 58.0:
			return false
	return true


func _settle_crates(delta: float) -> void:
	for crate in crates:
		var bottom: float = crate.position.y + 28.0
		var support := GROUND_Y
		for rect in SOLIDS:
			if crate.position.x >= rect.position.x and crate.position.x <= rect.end.x \
					and rect.position.y >= bottom - 4.0 and rect.position.y < support:
				support = rect.position.y
		if bottom < support - 1.0:
			crate.position.y = minf(crate.position.y + 620.0 * delta, support - 28.0)


func _support_top(x: float, prev_feet: float, feet: float) -> float:
	var best := -1.0
	var tops: Array = [GROUND_Y]
	for rect in SOLIDS:
		if x >= rect.position.x - 6.0 and x <= rect.end.x + 6.0:
			tops.append(rect.position.y)
	for crate in crates:
		if absf(x - crate.position.x) <= 32.0:
			tops.append(crate.position.y - 28.0)
	for top in tops:
		if prev_feet <= top + 2.0 and feet >= top and (best < 0.0 or top < best):
			best = top
	return best


## The brick tower (door) and the castle (gate) are solid walls;
## each opens only at ground level, through its doorway.
func _wall_blocks(from_x: float, to_x: float, feet: float) -> bool:
	var through_door := door_open and feet > GROUND_Y - 130.0
	if not through_door:
		if from_x <= 686.0 and to_x > 686.0 and feet > 110.0:
			return true
		if from_x >= 786.0 and to_x < 786.0 and feet > 110.0:
			return true
	var through_gate := gate_open and feet > GROUND_Y - 130.0
	if not through_gate and from_x <= 1128.0 and to_x > 1128.0 and feet > 270.0:
		return true
	return false
