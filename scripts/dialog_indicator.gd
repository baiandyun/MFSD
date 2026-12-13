extends Control
## 对话框右下角的**进程提示**（「继续」指示器）。两种状态：
##
##   TYPING —— 三个淡蓝色小圆点，依次上下轻跳（「正在打字…」）
##   READY  —— 一个倒三角，缓慢上下浮动（「可以点下一句了」）
##
## 刻意做得**不抢眼**：点小、颜色是压过饱和度的淡蓝、上下幅度只有几个像素、
## 周期也不快。要调就动下面那组常量，**别去改节点尺寸** —— 节点是画布，
## 图形按 `size` 居中画，改尺寸只是挪位置。
##
## ⚠️ `mouse_filter` 必须是 IGNORE(2)。这个控件盖在对话框上，STOP 会把点击
## 吃掉，整块对话框就点不动了 —— 和 `Shade` / `Line` 是同一类坑。
##
## 状态不由它自己判断：`scripts/dialog_box.gd` 在 `play_line()` 里切 TYPING、
## 在 `_finish_line()` 里切 READY（自然打完和被 `skip()` 都走 `_finish_line`）。

enum State { HIDDEN, TYPING, READY }

## 淡蓝，和「所属」那行同一个色系（0.55, 0.82, 1），但压一点饱和 + 半透明。
const TINT := Color(0.62, 0.85, 1.0, 0.9)

## 圆点：半径 / 相邻间距 / 上下幅度 / 周期 / 相邻相位差
## 相位差用「圈」为单位：0.25 圈 × 0.52s ≈ 0.13s，后一个比前一个晚这么久起跳。
const DOT_R := 3.2
const DOT_GAP := 13.0
const DOT_AMP := 3.5
const DOT_PERIOD := 0.52
const DOT_PHASE := 0.25

## 倒三角：底宽 / 高 / 上下幅度 / 周期。比圆点更慢更轻 —— 它是「停在这儿等你」。
const TRI_W := 15.0
const TRI_H := 11.0
const TRI_AMP := 4.0
const TRI_PERIOD := 1.15

var _state: State = State.HIDDEN
## 从切到当前状态起走了多久。切状态时归零，所以每种状态都从「起手位置」开始。
var _t := 0.0


func set_state(s: State) -> void:
	if s == _state:
		return
	_state = s
	_t = 0.0
	visible = s != State.HIDDEN
	queue_redraw()


func _process(delta: float) -> void:
	if _state == State.HIDDEN:
		return
	_t += delta
	queue_redraw()


func _draw() -> void:
	var c: Vector2 = size * 0.5
	if _state == State.TYPING:
		for i in 3:
			var ph: float = _t / DOT_PERIOD + float(i) * DOT_PHASE
			var y: float = c.y - DOT_AMP * sin(TAU * ph)
			draw_circle(Vector2(c.x + (float(i) - 1.0) * DOT_GAP, y), DOT_R, TINT)
	elif _state == State.READY:
		# 倒三角：上边两点在下、底下一顶点朝下。
		var top: float = c.y - TRI_AMP * sin(TAU * _t / TRI_PERIOD) - TRI_H * 0.5
		draw_colored_polygon(PackedVector2Array([
			Vector2(c.x - TRI_W * 0.5, top),
			Vector2(c.x + TRI_W * 0.5, top),
			Vector2(c.x, top + TRI_H),
		]), TINT)
