extends Node
## 玩法：以原点为圆心、半径 tag_radius 的圆上随机取一个 tag 点。
## 玩家水平位置离 tag calm_near~calm_far 时没事；比 calm_far 更远开始从四角变黑
## （越远越黑、tv_error 越响），到 reset_dist 才全黑 → 等 2s → 送回原点并重新抽 tag；
## 比 calm_near 更近开始从四角变白，到 quit_dist 才全白 → 等 2s → 退出游戏。
## 渐变正好在判定距离处走满，之前一直留着一块能看路的透明区。

@export var tag_radius: float = 60.0             ## tag 所在圆的半径（米）
@export var calm_near: float = 30.0              ## 安全区近界（比这更近开始变白）
@export var calm_far: float = 90.0               ## 安全区远界（比这更远开始变黑）
@export var black_complete_dist: float = 120.0   ## 到这个距离正好全黑（= 判定距离）
@export var white_complete_dist: float = 6.0     ## 到这个距离正好全白（= 判定距离）
@export var reset_dist: float = 120.0            ## 到这里黑屏 → 等待 → 回原点
@export var quit_dist: float = 6.0               ## 到这里白屏 → 等待 → 退出
@export var wait_seconds: float = 2.0            ## 全黑后等多久（送回起点）
@export var sound_fade_seconds: float = 1.5      ## 等待期间 tv_error 淡出时长
@export var tv_quiet_db: float = -45.0           ## 刚开始变黑时的音量
@export var tv_loud_db: float = -8.0             ## 全黑时的音量

## 抵达目标之后的结局演出（用户 2026-11-24 定的节奏）：
##   全白 → 停 `white_hold_seconds` → 用 `white_to_black_seconds` 渐黑
##   → 停 `ending_black_hold_seconds` → 进 `story/ending.txt`。
@export var white_hold_seconds: float = 1.0
@export var white_to_black_seconds: float = 3.0
@export var ending_black_hold_seconds: float = 2.0

const SceneFaderScript := preload("res://scripts/scene_fader.gd")
const StoryDirectorScript := preload("res://scripts/story_director.gd")
const STORY_SCENE := "res://scenes/story.tscn"
const ENDING_CHAPTER := "res://story/ending.txt"

@onready var _player: CharacterBody3D = $"../Player"
@onready var _rect: ColorRect = $"../FadeOverlay/Rect"
@onready var _tv: AudioStreamPlayer = $"../TvError"
@onready var _fader: SceneFaderScript = get_node("/root/SceneFader")

## 「太远被送回起点」这套演出走完了（已经回到原点、已经解冻）。
## 3D 关的台词时间线靠它接「第一次被送回来」那两句（见 `test_3d_intro.gd`）。
signal black_reset_done

var _mat: ShaderMaterial
var _tag := Vector2.ZERO
var _spawn := Vector3.ZERO
var _busy := false


func _ready() -> void:
	_mat = _rect.material as ShaderMaterial
	_spawn = _player.global_position
	_setup_tv_loop()
	_new_tag()


func _process(_delta: float) -> void:
	if _busy:
		return
	var dist := _horizontal_dist()
	# 90→120 渐黑、到 120 才全黑；30→6 渐白、到 6 才全白，中途一直留着能看路的中心
	var black_t := clampf((dist - calm_far) / maxf(black_complete_dist - calm_far, 0.001), 0.0, 1.0)
	var white_t := clampf((calm_near - dist) / maxf(calm_near - white_complete_dist, 0.001), 0.0, 1.0)
	_apply_effects(black_t, white_t)
	_update_tv(black_t)

	if dist >= reset_dist:
		_start_black_reset()
	elif dist <= quit_dist:
		_start_white_quit()


func _horizontal_dist() -> float:
	var p := _player.global_position
	return Vector2(p.x, p.z).distance_to(_tag)


func _new_tag() -> void:
	var angle := randf() * TAU
	_tag = Vector2(cos(angle), sin(angle)) * tag_radius


func _apply_effects(black_t: float, white_t: float) -> void:
	_mat.set_shader_parameter("dark_amount", black_t)
	_mat.set_shader_parameter("white_amount", white_t)


## tv_error 跟着变黑程度从轻到响；黑度归零就停
func _update_tv(black_t: float) -> void:
	if black_t <= 0.001:
		if _tv.playing:
			_tv.stop()
		return
	if not _tv.playing:
		_tv.volume_db = tv_quiet_db
		_tv.play()
	_tv.volume_db = lerpf(tv_quiet_db, tv_loud_db, black_t)


## tv_error 素材只有 5.57s，循环播；副本不影响别处对同一素材的使用
func _setup_tv_loop() -> void:
	var wav := _tv.stream as AudioStreamWAV
	if wav == null:
		return
	var looped := wav.duplicate() as AudioStreamWAV
	looped.loop_mode = AudioStreamWAV.LOOP_FORWARD
	looped.loop_begin = 0
	looped.loop_end = int(looped.get_length() * looped.mix_rate)
	_tv.stream = looped


## 200m：全黑 → 冻结角色、声音 1.5s 淡出 → 等 2s → 回原点、重新抽 tag
func _start_black_reset() -> void:
	_busy = true
	_player.call("set_frozen", true)
	_apply_effects(1.0, 0.0)
	create_tween().tween_property(_tv, "volume_db", -60.0, sound_fade_seconds)

	await get_tree().create_timer(wait_seconds).timeout
	if _tv.playing:
		_tv.stop()
	_player.global_position = _spawn
	_player.velocity = Vector3.ZERO
	_new_tag()
	_apply_effects(0.0, 0.0)
	_player.call("set_frozen", false)
	_busy = false
	black_reset_done.emit()


## 6m：全白 → 冻结角色 → 停 1s → 3s 渐黑 → 停 2s → **进结局正文**
## （2026-11-24 用户要求；以前是 `get_tree().quit()`）。
##
## 白 → 黑走的是 `SceneFader.fade_out()`：它的黑幕（layer 100）压在 `corner_fade`
## 的白场上面，从 0 推到 1 就是「白渐渐被黑吃掉」。渐完再停 2s，然后切场景。
func _start_white_quit() -> void:
	_busy = true
	_player.call("set_frozen", true)
	_apply_effects(0.0, 1.0)

	await get_tree().create_timer(white_hold_seconds).timeout
	await _fader.fade_out(white_to_black_seconds)
	await get_tree().create_timer(ending_black_hold_seconds).timeout

	# 正文要可见光标（3D 关一直抓着鼠标）。
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# 下一份剧本 + 跳过开场白线动画（从黑里淡入，不该再演一遍开场）。
	StoryDirectorScript.request_chapter(ENDING_CHAPTER, true)
	# ⚠️ **不 await**：换场景会把本节点 free 掉（和 SceneFader 文件头同一个坑）。
	_fader.enter_scene(STORY_SCENE, 0.0)
