extends CanvasLayer
## 3D 关右上角的操作提示：WASD 移动 + LS 奔跑。
##
## 时间轴**从进入场景算起**（`_ready()` 那一刻 —— 此时黑幕还没散）：
##   1s  → 开始淡入（`FADE_SEC` 秒）
##   7s  → 开始淡出（`FADE_SEC` 秒），淡完 `visible = false`
## 也就是「淡出」的 7s 指的是**进场后 7 秒**，不是「显示满 7 秒」。
## 想改成后者就调 `HIDE_DELAY`。
##
## 【分工】只负责显示：整棵子树 `mouse_filter = IGNORE`，不碰输入、不碰玩家状态。
## 「现在能不能控制角色」是 `water_walker.gd` 的事。
##
## 【样式】键帽抄 `scenes/story.tscn` 里 K/L/O 小控件那一套（黑底 0.5、白边 0.75、
## 圆角 7、字体 `font_1-0.2.ttf` + 阴影），保证玩家看到的 UI 是一套东西。
##
## 挂载：`scenes/test_3d.tscn` 里的 `ControlHint`（整场景实例）。

## 进场后多久开始淡入（秒）。
const SHOW_DELAY := 1.0
## 进场后多久开始淡出（秒）。**从进场算**，不是从淡入完算。
const HIDE_DELAY := 7.0
## 淡入 / 淡出各用多久（秒）。
const FADE_SEC := 0.6

@onready var _root: Control = $Root


func _ready() -> void:
	_root.visible = false
	_root.modulate.a = 0.0
	_play()


func _play() -> void:
	await get_tree().create_timer(SHOW_DELAY, false).timeout
	_root.visible = true
	var in_tw: Tween = create_tween()
	in_tw.tween_property(_root, "modulate:a", 1.0, FADE_SEC)
	await in_tw.finished

	# 淡出起点固定在「进场后 HIDE_DELAY 秒」—— 把已经花掉的
	# SHOW_DELAY + FADE_SEC 扣掉再等。调时间轴只动上面三个常量。
	var hold: float = maxf(HIDE_DELAY - SHOW_DELAY - FADE_SEC, 0.0)
	await get_tree().create_timer(hold, false).timeout

	var out_tw: Tween = create_tween()
	out_tw.tween_property(_root, "modulate:a", 0.0, FADE_SEC)
	await out_tw.finished
	_root.visible = false
