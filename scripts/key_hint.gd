extends Control
## 右上角的键位小提示：一个键帽（`K` / `L`）+ 下面一行功能名（「快进」/「回顾」）。
##
## 【为什么是一个脚本而不是两个】「快进」和「回顾」两个控件长得一模一样，
## 区别**全在场景里**（`KeyText` 和 `Hint` 那两行字）。fork 成两个文件的话
## 「亮起来长什么样」会慢慢长成两套，玩家一眼就能看出是两个人做的。
##
## 【分工】和 `dialog_indicator.gd` 一样 —— **它只管画和收点击，不知道自己在干什么**。
## 「快进」的意思在 `story_director._ff`，这里只有一个 `_active` 用来决定亮不亮。
##
## ⚠️ `mouse_filter` 必须是 **STOP(0)**（在场景里设的）—— 设成 IGNORE 的话
## 点击会漏到导演那边被当成「翻页」，点一下控件剧情就往下走一句。
##
## 挂载点：`scenes/story.tscn` 的 `FastForwardHint` / `BacklogHint`
## （各子节点：`KeyBox` / `KeyBox/KeyText` / `Hint`）。

## 没开的时候整块压暗到多透明。
## ⚠️ 注意语义：这是 **modulate 的 alpha**，数值越小越透明（越看不见）。
const IDLE_ALPHA := 0.55
## 开着的时候键帽那行字的颜色。淡蓝，和回顾面板里的说话人名字同色系。
const KEY_ACTIVE := Color(0.62, 0.85, 1.0, 1.0)
const KEY_IDLE := Color(1.0, 1.0, 1.0, 0.9)

## 点了一下。**带不带参数、什么意思都由接收方定** —— 这里只是「有人按了」。
signal pressed

@onready var _key: Label = $KeyBox/KeyText

var _active := false


func _ready() -> void:
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	set_active(false)


func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	# 只认「左键按下」。**released 也要挡掉** —— 不然一次点击会发两次信号，
	# 开关式的状态被翻两次 = 看着像没反应。
	if mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed:
		return
	pressed.emit()
	accept_event()


## 亮 / 暗。**只改 modulate 和键帽字色**，不换节点、不换子资源。
func set_active(on: bool) -> void:
	_active = on
	modulate.a = 1.0 if on else IDLE_ALPHA
	if _key:
		_key.add_theme_color_override("font_color", KEY_ACTIVE if on else KEY_IDLE)


func is_active() -> bool:
	return _active
