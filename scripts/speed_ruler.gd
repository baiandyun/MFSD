extends Control
## 设置面板里的刻度尺滑块（2026-11-24）。**两条设置共用这一个脚本** ——
## 范围/步长由 `configure()` 传进来，不写死：
##   文本播放速度 0.5x ~ 3.0x（每格 0.1）
##   快进速度     0.1x ~ 3.0x（每格 0.1）
##
## 视觉参考 `Background_resource/character/game/eg/屏幕截图 2026-11-24 211525.png`：
##   一条横线 + 一排竖刻度（**两端更长**），横线上方一个**倒三角**指着当前刻度。
##   两端写最小值 / 最大值；当前值由面板左边的 Label 显示。
##
## 交互：点尺面 / 按住拖动都能改值；值只在**跨过一格**时才发 `value_changed`。
##
## 只负责「画 + 改值」，设置存哪、怎么持久化是 `settings_panel.gd` 的事。

## 字体和主菜单一致（系统字体）。`_draw` 拿不到主题里 Label 的字体，直接引用。
const FONT := preload("res://Background_resource/gal_test/ui_font.tres")

signal value_changed(value: float)

## 尺面左右留白（两端刻度的 x）。
const PAD_X := 10.0
## 横线的 y。上方留给倒三角，下方留给两端的文字。
const BASE_Y := 56.0
## 普通 / 两端刻度的长度（从横线往上画）。
const TICK_H := 8.0
const TICK_H_END := 18.0
## 倒三角的宽、高、与最高刻度的间隙。
const THUMB_W := 14.0
const THUMB_H := 12.0
const THUMB_GAP := 4.0

const LINE_W := 1.5
const FONT_SIZE := 14
const COL_LINE := Color(1.0, 1.0, 1.0, 0.85)
const COL_TICK := Color(1.0, 1.0, 1.0, 0.55)
const COL_THUMB := Color(1.0, 1.0, 1.0, 0.95)
const COL_TEXT := Color(1.0, 1.0, 1.0, 0.7)

## 范围 / 步长。面板 `configure()` 会改；默认是文本速度那一套。
@export var value_min := 0.5
@export var value_max := 3.0
@export var value_step := 0.1

var _value: float = 1.0
var _dragging := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	custom_minimum_size.y = BASE_Y + 26.0


## 面板在 `_sync()` 之前调：换成这条设置的范围。
func configure(min_value: float, max_value: float, step: float) -> void:
	value_min = min_value
	value_max = max_value
	value_step = maxf(step, 0.001)
	_value = _sanitize(_value)
	queue_redraw()


func get_value() -> float:
	return _value


## 摆一个值（不触发 `value_changed` —— 打开面板时用，免得回头又存一次盘）。
func set_value(v: float) -> void:
	var snapped := _sanitize(v)
	if is_equal_approx(snapped, _value):
		return
	_value = snapped
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_dragging = true
			_set_from_x(mb.position.x)
			accept_event()
		elif _dragging:
			_dragging = false
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_set_from_x((event as InputEventMouseMotion).position.x)
		accept_event()


## 横坐标 → 最近的刻度。尺子外也能拖：夹到两端。
func _set_from_x(local_x: float) -> void:
	var x0 := PAD_X
	var x1 := maxf(size.x - PAD_X, x0 + 1.0)
	var steps := _step_count()
	var t := clampf((local_x - x0) / (x1 - x0), 0.0, 1.0)
	var next := value_min + float(int(round(t * float(steps)))) * value_step
	next = _sanitize(next)
	if is_equal_approx(next, _value):
		return
	_value = next
	queue_redraw()
	value_changed.emit(_value)


func _draw() -> void:
	var x0 := PAD_X
	var x1 := maxf(size.x - PAD_X, x0 + 1.0)
	var steps := _step_count()

	# 1. 横线 + 刻度（两端更长）。
	draw_line(Vector2(x0, BASE_Y), Vector2(x1, BASE_Y), COL_LINE, LINE_W)
	for i in range(steps + 1):
		var x := lerpf(x0, x1, float(i) / float(steps))
		var h: float = TICK_H_END if (i == 0 or i == steps) else TICK_H
		draw_line(Vector2(x, BASE_Y), Vector2(x, BASE_Y - h), COL_TICK, LINE_W)

	# 2. 两端的速度值。**两端去掉多余的 `.0`**（用户要「最右写 3x」，不是 3.0x）；
	# 中间那个「当前值」才用一位小数。
	var label_y := BASE_Y + 20.0
	draw_string(FONT, Vector2(x0, label_y), _endpoint_text(value_min),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, FONT_SIZE, COL_TEXT)
	var right_text := _endpoint_text(value_max)
	var right_w := FONT.get_string_size(right_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			FONT_SIZE).x
	draw_string(FONT, Vector2(x1 - right_w, label_y), right_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, FONT_SIZE, COL_TEXT)

	# 3. 倒三角：底边朝上、尖朝下，悬在最高刻度上面。
	# ⚠️ 横坐标用**全程比例** `(值-min)/(max-min)` —— 别拿「值/格数」当比例
	# （那是格数，1.0x 会被画到第一格里，看着像「指在格子里」）。
	var tx := lerpf(x0, x1, (_value - value_min) / (value_max - value_min))
	var apex := Vector2(tx, BASE_Y - TICK_H_END - THUMB_GAP)
	var top := apex.y - THUMB_H
	var half := THUMB_W * 0.5
	draw_colored_polygon(PackedVector2Array([
		apex,
		Vector2(tx - half, top),
		Vector2(tx + half, top),
	]), COL_THUMB)


func _step_count() -> int:
	return maxi(1, int(round((value_max - value_min) / maxf(value_step, 0.001))))


func _sanitize(v: float) -> float:
	return clampf(snappedf(v, value_step), value_min, value_max)


## 两端刻度文字：一位小数，但整数去掉 `.0`（`3` → `3x`，不是 `3.0x`）。
func _endpoint_text(v: float) -> String:
	var s := "%.1f" % v
	if s.ends_with(".0"):
		s = s.substr(0, s.length() - 2)
	return s + "x"
