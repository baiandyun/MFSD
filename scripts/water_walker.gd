extends CharacterBody3D
## 第一人称「水上行走」控制器：角色只有摄像机，没有模型。
## WASD / 方向键 移动，鼠标转头，Esc 释放/重新捕获鼠标。

@export var walk_speed: float = 1.5          ## 走路速度（米/秒）
@export var run_speed: float = 3.0           ## 按住 Shift 的奔跑速度（米/秒）
@export var speed_change_rate: float = 20.0  ## 速度变化的快慢（越大越突然）
@export var mouse_sensitivity: float = 0.0025 ## 鼠标灵敏度（弧度/像素）

@onready var camera: Camera3D = $Camera3D
@export var water_path: NodePath = ^"../Water"  ## 水面节点，用来驱动行走涟漪

## 踩水脚步声（素材在 Background_resource/audio，四段随机轮播）
const STEP_STREAMS := [
	preload("res://Background_resource/audio/stepwater3.wav"),
	preload("res://Background_resource/audio/stepwater4.wav"),
	preload("res://Background_resource/audio/stepwater5.wav"),
	preload("res://Background_resource/audio/stepwater6.wav"),
]
## 四段素材原始响度差得比较多，分别补增益、按 RMS 对齐到同一听感
const STEP_GAIN_DB := [13.8, 13.5, 18.1, 15.9]
const STEP_PITCH_JITTER := 0.08

@export var step_volume_db: float = -3.0      ## 脚步声总音量微调
@export var step_walk_interval: float = 0.52  ## 走路时两步之间的间隔（秒）
@export var step_run_interval: float = 0.33   ## 奔跑时两步之间的间隔（秒）

## 视角：转视角的拖动惯性 + 走路晃动
@export var look_drag: float = 14.0     ## 镜头追鼠标的速度（越大越跟手，越小越「拖」）
@export var bob_height: float = 0.012   ## 走路的上下晃动幅度（米）
@export var bob_sway: float = 0.008     ## 走路的左右摇摆幅度（米）
@export var bob_roll: float = 0.003     ## 摇摆带出的轻微侧倾（弧度）
@export var bob_stride: float = 1.7     ## 一个完整摇晃周期走过的距离（米）
@export var bob_run_stride_scale: float = 1.5  ## 奔跑时步幅放大倍数（越大晃动频率越低）

@onready var _step_a: AudioStreamPlayer = $StepAudioA
@onready var _step_b: AudioStreamPlayer = $StepAudioB

var _step_timer: float = 0.0
var _step_moving: bool = false
var _step_use_b: bool = false
var _last_step_index: int = -1

var _water: MeshInstance3D
var frozen: bool = false  ## 玩法演出等待时锁住移动（鼠标视角仍可转）
## 进场淡入期间**连视角一起锁**（`SceneFader.enter_scene()` 调，见场景里的
## `control_lock` 组）。和 `frozen` 分开：那个是玩法演出用的，视角还要能用。
var control_locked: bool = false

var _look_yaw: float = 0.0    ## 鼠标输入累积出的目标朝向
var _look_pitch: float = 0.0  ## 鼠标输入累积出的目标俯仰
var _cam_base := Vector3.ZERO ## 摄像机的原始本地位置（晃动围绕它叠加）
var _bob_phase: float = 0.0
var _bob_weight: float = 0.0  ## 0=没在走，1=正常晃动（平滑过渡）

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _current_speed: float = 4.0
const PITCH_LIMIT: float = 1.5533  # 约 89 度，防止摄像机翻过头


func _ready() -> void:
	_current_speed = walk_speed
	_water = get_node_or_null(water_path) as MeshInstance3D
	_look_yaw = rotation.y
	_look_pitch = camera.rotation.x
	_cam_base = camera.position
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	# 启动时把游戏窗口提到最前并抢焦点，否则键盘事件会被编辑器吃掉
	DisplayServer.window_move_to_foreground()


func _unhandled_input(event: InputEvent) -> void:
	# 进场淡入期间连鼠标视角都不收 —— 画面还没亮，镜头先转过去会破坏构图。
	if control_locked:
		return
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		# 鼠标只改「目标」角度，镜头在 _process 里带着惯性追过去
		_look_yaw -= event.relative.x * mouse_sensitivity
		_look_pitch = clampf(
			_look_pitch - event.relative.y * mouse_sensitivity,
			-PITCH_LIMIT,
			PITCH_LIMIT
		)
	elif event.is_action_pressed("ui_cancel"):
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


## 演出等待时由 zone_rule 调用
func set_frozen(value: bool) -> void:
	frozen = value
	if value:
		velocity = Vector3.ZERO


## 进场淡入期间由 `SceneFader.enter_scene()` 调用（Player 在 `control_lock` 组里）。
## 和 `set_frozen()` 的区别：`frozen` 只停走路、视角照转；这个连视角一起锁。
func set_control_locked(value: bool) -> void:
	control_locked = value
	if value:
		velocity = Vector3.ZERO


func _process(delta: float) -> void:
	_update_look(delta)
	_update_head_bob(delta)


## 视角拖动：镜头用指数插值追目标角度，稍微落后于鼠标一点再追上来
func _update_look(delta: float) -> void:
	var t := 1.0 - exp(-look_drag * delta)
	rotation.y = lerp_angle(rotation.y, _look_yaw, t)
	camera.rotation.x = lerpf(camera.rotation.x, _look_pitch, t)


## 走路/奔跑的轻微晃动：上下两拍、左右一拍，还带一点侧倾；速度和步幅走
func _update_head_bob(delta: float) -> void:
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	var moving := horizontal_speed > 0.1 and is_on_floor()
	_bob_weight = move_toward(_bob_weight, 1.0 if moving else 0.0, delta * 6.0)

	var run_t := clampf((horizontal_speed - walk_speed) / maxf(run_speed - walk_speed, 0.001), 0.0, 1.0)
	# 奔跑时步幅更大，晃动频率只比走路略快，不跟着速度线性翻倍
	var stride := bob_stride * lerpf(1.0, bob_run_stride_scale, run_t)
	_bob_phase += delta * horizontal_speed / maxf(stride, 0.01) * TAU
	var amp := bob_height * (1.0 + run_t * 0.8) * _bob_weight
	var sway := bob_sway * (1.0 + run_t * 0.6) * _bob_weight
	var wave_side := sin(_bob_phase)
	var wave_up := sin(_bob_phase * 2.0)

	camera.position = _cam_base + Vector3(wave_side * sway, wave_up * amp, 0.0)
	camera.rotation.z = -wave_side * bob_roll * (1.0 + run_t * 0.6) * _bob_weight


func _physics_process(delta: float) -> void:
	if frozen or control_locked:
		velocity = Vector3.ZERO
		return

	# 重力
	if not is_on_floor():
		velocity.y -= _gravity * delta

	# 水平移动（方向相对当前朝向）
	var input_dir := _read_move_input()
	var direction := (global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	# 按住 Shift（左 Shift 或右 Shift 都认）奔跑
	var target_speed := run_speed if Input.is_key_pressed(KEY_SHIFT) else walk_speed
	_current_speed = move_toward(_current_speed, target_speed, speed_change_rate * delta)

	velocity.x = direction.x * _current_speed
	velocity.z = direction.z * _current_speed

	move_and_slide()

	_update_footsteps(delta)

	# 行走涟漪暂时关闭（2026-11-17，效果待重新设计）
	# _update_water_wake()


## 踩水脚步声：站着不响；间隔随速度在走路/奔跑两个值之间插值
func _update_footsteps(delta: float) -> void:
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	if horizontal_speed < 0.1 or not is_on_floor():
		_step_timer = 0.0
		_step_moving = false
		return
	if not _step_moving:
		_step_moving = true
		_step_timer = 0.0  # 起步立刻踩第一下
	_step_timer -= delta
	if _step_timer > 0.0:
		return
	_play_step()
	var run_t := clampf((horizontal_speed - walk_speed) / maxf(run_speed - walk_speed, 0.001), 0.0, 1.0)
	_step_timer = lerpf(step_walk_interval, step_run_interval, run_t)


## 两段素材随机播，但不会连着同一段；两个播放器轮流用，尾巴不会被下一脚截断
func _play_step() -> void:
	var idx := randi() % STEP_STREAMS.size()
	if idx == _last_step_index:
		idx = (idx + 1) % STEP_STREAMS.size()
	_last_step_index = idx
	var player: AudioStreamPlayer = _step_b if _step_use_b else _step_a
	_step_use_b = not _step_use_b
	player.stream = STEP_STREAMS[idx]
	player.volume_db = STEP_GAIN_DB[idx] + step_volume_db
	player.pitch_scale = 1.0 + randf_range(-STEP_PITCH_JITTER, STEP_PITCH_JITTER)
	player.play()


## 把水平速度传给水面着色器：走得越快，脚下的涟漪越明显
func _update_water_wake() -> void:
	if _water == null:
		return
	var mat := _water.material_override as ShaderMaterial
	if mat == null:
		return
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	mat.set_shader_parameter("wake_strength", clampf(horizontal_speed / maxf(run_speed, 0.001), 0.0, 1.0))


func _read_move_input() -> Vector2:
	var x := 0.0
	var y := 0.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		y += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		x += 1.0
	return Vector2(x, y)
