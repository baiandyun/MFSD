extends Node3D
## 3D 关的场景控制器：**底部字幕时间线 + Esc 侧边栏**。只在这一个场景里用。
##
## 【侧边栏】Esc 调出 `scenes/pause_menu.tscn`（和 gal 同一个）。三条去向信号
## 由这里接：退回主菜单 / 退回桌面 / 读档。⚠️ 打开时把鼠标放出来（3D 关平时
## 是 `CAPTURED`），关回去再抓回来；换场景那两条路要让**下一个场景**拿到
## 可见光标（主菜单和正文都要点）。
## 「保存游戏」在 3D 关里自动置灰 —— 没有正文快照可存，见 `pause_menu.refresh()`。
##
## 三段字幕：
##   1. 进场：4 句（3/3/3/4 秒），第 4 句读完后**空 20 秒**
##   2. 20 秒后：2 句（各 3 秒）
##   3. **第一次**被 `ZoneRule` 送回起点（`black_reset_done`）：2 句（2/3 秒）
##
## 字幕控件本身不淡入淡出 —— 一句直接换下一句，播完就收（用户 2026-11-24 定的）。
## 台词和秒数全在本文件顶部；改内容不用动 `subtitle.gd` / `subtitle.tscn`。
##
## ⚠️ 第 3 段一旦触发，**第 1/2 段剩下的台词就不再补播**（`_reset_spoken` 闸门）：
## 玩家已经跑远了，还在念「这破地方怎么都是水」会很怪。

## 进场后多久开始第一句（秒）。等 `SceneFader` 那 1 秒黑幕淡完再出声。
const INTRO_DELAY := 1.0
## 第 4 句读完到第 5 句之间空多久（秒）。
const MID_GAP := 20.0

## 鸽子（浅绿色是字幕控件的颜色，这里只管文字）。
const BLOCK_A := [
	{"text": "鸽子：呃...这里是什么地方...", "sec": 3.0},
	{"text": "鸽子：铃兰小姐也不提前说一声", "sec": 3.0},
	{"text": "鸽子：这都给我干哪来了...", "sec": 3.0},
	{"text": "鸽子：不知道大家怎么样了？先看看怎么离开这里吧...", "sec": 4.0},
]

const BLOCK_B := [
	{"text": "鸽子：这破地方怎么都是水", "sec": 3.0},
	{"text": "鸽子：一望无际的到底朝哪边走呢...？", "sec": 3.0},
]

const BLOCK_RESET := [
	{"text": "鸽子：不对，不是这边", "sec": 2.0},
	{"text": "鸽子：一定有什么方法可以判断朝哪边走...", "sec": 3.0},
]

const SubtitleScript := preload("res://scripts/subtitle.gd")
const PauseMenuScript := preload("res://scripts/pause_menu.gd")
const SceneFaderScript := preload("res://scripts/scene_fader.gd")

const MENU := "res://scenes/main_menu.tscn"
const STORY := "res://scenes/story.tscn"

@onready var _subtitle: SubtitleScript = $Subtitle
@onready var _zone: Node = $ZoneRule
## 侧边栏在 `PauseLayer`（CanvasLayer 10）里 —— 不然会被字幕(4)/键位提示(3) 盖住。
@onready var _pause: PauseMenuScript = $PauseLayer/PauseMenu
@onready var _fader: SceneFaderScript = get_node("/root/SceneFader")

var _reset_spoken := false


func _ready() -> void:
	# `_zone` 是 Node 静态类型，直接点信号名会编译失败（Node 上没有这个成员），
	# 用字符串名连。
	_zone.connect("black_reset_done", _on_black_reset_done)

	_pause.menu_requested.connect(_on_pause_menu_requested)
	_pause.quit_requested.connect(_on_pause_quit_requested)
	_pause.load_requested.connect(_on_pause_load_requested)
	_pause.closed.connect(_on_pause_closed)

	_play_intro()


## Esc = 侧边栏。**开在这里，关在 `pause_menu` 自己那儿**（它一开就把整棵树暂停，
## 本节点收不到输入了）。3D 关平时抓着鼠标，菜单要用光标点按钮。
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and not _pause.is_open():
		_pause.open()
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		get_viewport().set_input_as_handled()


## 侧边栏正常收起（Esc / 关闭动画开始）→ 把鼠标抓回来继续走。
func _on_pause_closed() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


## 退回主菜单。`pause_menu._on_yes_pressed()` 已经先 `hide_now()` 解暂停了。
func _on_pause_menu_requested() -> void:
	# 主菜单要可见光标（`closed` 那一刻又抓回去了，这里覆盖回来）。
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_fader.change_scene(MENU)


func _on_pause_quit_requested() -> void:
	get_tree().quit()


## 读档：存档面板已经 `SaveManager.request_load(slot)` 了，换回正文场景，
## `story_director._ready()` 会 `consume_pending_load()` 并恢复那一刻。
func _on_pause_load_requested(_slot: int) -> void:
	_pause.hide_now()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_fader.change_scene(STORY)


func _play_intro() -> void:
	await get_tree().create_timer(INTRO_DELAY, false).timeout
	if _reset_spoken:
		return
	await _subtitle.play(BLOCK_A)
	if _reset_spoken:
		return
	await get_tree().create_timer(MID_GAP, false).timeout
	if _reset_spoken:
		return
	await _subtitle.play(BLOCK_B)


func _on_black_reset_done() -> void:
	if _reset_spoken:
		return
	_reset_spoken = true
	_subtitle.play(BLOCK_RESET)
