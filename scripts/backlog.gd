extends Control
## 回顾面板（L 键）：把之前出现过的台词倒出来看。
##
## 【分工】和 `dialog_indicator.gd` / `key_hint.gd` 一样 —— **它只管画和收滚轮，
## 不知道「哪句该被记下来」**。历史由 `story_director._history` 攒着，
## 开的时候整包递进来（`open(history)`）。这样「记什么、什么时候记」只有一份。
##
## 【为什么用一个 RichTextLabel 而不是一堆 Label】滚轮是它自带的（`scroll_active`），
## 不用自己接事件算偏移、也不用管「滚到头了别越界」；名字和正文的样式差异
## 直接用 BBCode 表达（`[color=]`）。整个面板只有一个文本节点。
##
## ⚠️ **正文里的 `[` 必须转义成 `[lb]`** —— `bbcode_enabled` 开着的时候，
## 台词里出现 `[` 会被当成标签的开头，后面那半句直接消失，**而且不报错**。
##
## ⚠️ **滚轮做在根节点上（`_gui_input`），`Text` 的 `mouse_filter` 设成 IGNORE。**
## 交给 RichTextLabel 自己接的话，滚轮只有正好落在文字那一块上才管用，
## 落在框内留白 / 框外暗幕上就没反应 —— 玩家会以为「翻页坏了」。
##
## 【动画】开：框先弹出来（缩放 + 整块淡入）→ **等框弹完**文字才淡入；
## 关：文字先淡出 → 框再缩回去。用户原话「播放完毕后让文字淡出，关闭时同理」。
## ⚠️ tween 存成成员，开/关切换时 `kill()` 掉上一根 —— 不然快速连按 L
## 会有两根 tween 抢同一批属性，最后停在哪一帧看运气。
##
## 挂载点：`scenes/story.tscn` 的 `Backlog`
## （子节点：`Dim` / `Frame`（外圈）/ `Frame/Inner`（内圈）/ `Frame/Text`）。

## 说话人名字的颜色。
const SPEAKER_COLOR := Color(0.62, 0.85, 1.0)

## 一句都还没出现过就按了 L 时显示的东西。**空框会让人以为坏了。**
const EMPTY_HINT := "（还没有可以回顾的对话）"

## 框「弹」出来的时长 / 文字淡入、淡出的时长（秒）。
const FRAME_SEC := 0.32
const TEXT_SEC := 0.22
## 框弹出来时从多小开始缩（1.0 = 不缩）。
const FRAME_FROM_SCALE := 0.94
## 滚轮一格翻多少像素。
const WHEEL_STEP := 96.0
## 滚动条的透明度。**默认那一根是白花花的，比正文还抢眼**，压暗到只当「还有下文」
## 的提示用。设成 0 = 彻底不要那根（但也就看不出还有没有更多了）。
const SCROLLBAR_ALPHA := 0.35

@onready var _dim: ColorRect = $Dim
@onready var _frame: Panel = $Frame
@onready var _text: RichTextLabel = $Frame/Text

## 逻辑上的开/关。**和「动画放没放完」无关** —— `close()` 一进来就变 false，
## 导演那边立刻就能恢复吃输入（否则关的那 0.5 秒里点击全被吞掉，手感很怪）。
var _open := false
var _anim: Tween = null


func _ready() -> void:
	# 滚动条压暗一点，理由见 `SCROLLBAR_ALPHA`。
	# ⚠️ 用 `self_modulate` 而不是 `modulate` —— `modulate` 会和面板整体的
	# 淡入淡出叠乘，开面板那一瞬间滚动条会比正文更早亮起来，很跳。
	var sb: VScrollBar = _text.get_v_scroll_bar()
	if sb:
		sb.self_modulate = Color(1.0, 1.0, 1.0, SCROLLBAR_ALPHA)


func is_open() -> bool:
	return _open


## 打开并把 `history` 铺上去。`history` 是 `[{speaker, body}, ...]`，
## **`speaker` 是空格字符串 = 旁白**（只显正文，不显名字）。
func open(history: Array) -> void:
	_open = true
	visible = true
	_fill(history)
	_kill_anim()

	# ⚠️ **缩放要有支点**。不设 `pivot_offset` 是绕着左上角缩的，
	# 看着像「从右上角飞过来」而不是「在屏幕中间弹开」。
	_frame.pivot_offset = _frame.size * 0.5
	_frame.scale = Vector2.ONE * FRAME_FROM_SCALE
	_dim.modulate.a = 0.0
	_frame.modulate.a = 0.0
	_text.modulate.a = 0.0

	_anim = create_tween()
	_anim.set_parallel(true)
	_anim.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_anim.tween_property(_dim, "modulate:a", 1.0, FRAME_SEC)
	_anim.tween_property(_frame, "modulate:a", 1.0, FRAME_SEC)
	_anim.tween_property(_frame, "scale", Vector2.ONE, FRAME_SEC)
	# 文字**等框弹完**才淡入 —— 这就是用户要的「播放完毕后」。
	# `_text.modulate.a` 是乘在 `_frame.modulate.a` 上的，所以框在淡入的那段里
	# 文字照样是 0（0 × 任何数 = 0），不会提前冒出来。
	_anim.tween_property(_text, "modulate:a", 1.0, TEXT_SEC).set_delay(FRAME_SEC)

	_stick_to_bottom()


func close() -> void:
	if not _open:
		return
	_open = false
	_kill_anim()

	_anim = create_tween()
	_anim.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	# 先让文字退干净，再收框 —— 和开的时候镜像。
	_anim.tween_property(_text, "modulate:a", 0.0, TEXT_SEC)
	_anim.tween_property(_frame, "modulate:a", 0.0, FRAME_SEC)
	_anim.parallel().tween_property(_frame, "scale", Vector2.ONE * FRAME_FROM_SCALE, FRAME_SEC)
	_anim.parallel().tween_property(_dim, "modulate:a", 0.0, FRAME_SEC)
	_anim.finished.connect(_on_close_done)


func _on_close_done() -> void:
	# 动画跑完才真隐藏。看不见了还留着的话，那一层 STOP 会把整个屏幕的
	# 键鼠全吃掉 —— 表现就是「关掉回顾之后点什么都没反应」。
	visible = false


## 滚轮翻页。**故意做在根节点上**，理由见文件头（`Text` 是 IGNORE）。
## 根节点是 STOP，所以谁点过来都到这儿，然后 `accept_event()` 吃掉。
func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	if not mb.pressed:
		return
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			_scroll_by(-WHEEL_STEP)
		MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_by(WHEEL_STEP)
		_:
			return
	accept_event()


func _scroll_by(px: float) -> void:
	var sb: VScrollBar = _text.get_v_scroll_bar()
	if sb == null:
		return
	# 自己 clamp 一下：`max_value - page` 才是真正的底，直接用 `max_value`
	# 会多滚一屏（最后几行明明已经到底了还能继续往下拖）。
	sb.value = clampf(sb.value + px, 0.0, maxf(sb.max_value - sb.page, 0.0))


## 铺内容。旁白只上正文，有说话人的上「名字 + 正文」——
## **所属（affil）一律不显示**，用户明确说了不要。
func _fill(history: Array) -> void:
	var parts: PackedStringArray = []
	for entry: Dictionary in history:
		var who: String = str(entry.get("speaker", ""))
		var body: String = _escape(str(entry.get("body", "")))
		if who.is_empty():
			parts.append(body)
		else:
			parts.append("[color=#%s]%s[/color]  %s"
					% [SPEAKER_COLOR.to_html(false), _escape(who), body])
	if parts.is_empty():
		parts.append(EMPTY_HINT)
	_text.text = "\n\n".join(parts)


## 滚到最底下 —— 刚打开时该看到的是**最近**那几句，不是很久以前的。
##
## ⚠️ **必须等一帧**：`text` 刚设完，`get_line_count()` / 滚动条的 max
## 还是上一帧排版出来的旧值，当场调只会滚到一个不存在的行号上（或不滚）。
func _stick_to_bottom() -> void:
	await get_tree().process_frame
	var sb: VScrollBar = _text.get_v_scroll_bar()
	if sb:
		sb.value = sb.max_value


func _kill_anim() -> void:
	if _anim and _anim.is_valid():
		_anim.kill()
	_anim = null


## BBCode 转义。**只转 `[` 一个字符**，Godot 的字面方括号写法就是 `[lb]`。
static func _escape(s: String) -> String:
	return s.replace("[", "[lb]")
