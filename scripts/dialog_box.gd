extends Control
## 对话框控件：排版胶水 + 正文的打字机播放（含打字音）。
##
## 它是**控件**，不管流程 —— 「点击算跳过还是算下一句」不由它决定，
## 那是场景驱动的事（见 `scripts/story_director.gd`）。这样将来换成真正的
## 对话管理器，这个文件一行都不用动。
##
## 【排版】把「所属」钉死在「名字」右边。
## 为什么需要它：Godot 的 Label 是**绝对定位**的，`Name` 和 `Affil` 的 x 是在
## 编辑器里手写的（`Affil.x = Name.x + 名字宽 + gap`）。名字一长就会从所属
## **底下**穿过去 —— 而且 `Affil` 建在 `Name` 之后、**画在上层**，所以是所属
## 压住名字，两串字直接叠在一起。写死 x 的版本里 "XG" 只占 55px，名字稍长
## 一点就撞，这是一种「今天能看、明天换个人名就崩」的布局。
##
## 为什么不用 `HBoxContainer`：容器只能顶对齐 / 居中对齐，**做不出基线对齐**
## （蔚蓝档案的排法），而且会接管两个 Label 的 y —— 现在这两个 y 是按各自
## 字号单独算好的（40px 的在 454，28px 的在 467，下沿平齐），进容器就全乱了。
##
## 为什么不用 `RichTextLabel` 的内联字号（`[font_size=40]…[/font_size]`）：
## 那样确实能自动流动，但**混排字号的基线行为要重新验一遍**，而这里只有
## 两个元素、一个间距，用脚本钉住更直白。
##
## 【播放】正文按 `chars_per_second` 逐字显出来；`skip()` 立刻显全。
## 用 Label 自带的 `visible_characters`，**不拼字符串** —— 拼字符串每帧都要
## 重新排版全句；而 `visible_characters` 是「把后面的字藏起来」，**折行是按
## 整句算好再藏字的**，所以逐字显出来时行不会跳。
##
## 【打字音】吐字的时候「嗒」一下。**音色和音量在 `TypeSfx` 那个
## AudioStreamPlayer 节点上**（Inspector 的 `Stream` / `Volume Db`），
## 节奏和随机变调是下面两个 `@export`。细分见 `_tick()`。
##
## 【进程提示】右下角的 `Indicator` 只管画，**不自己判断状态** —— 由这里切：
## `play_line()` → TYPING（三个淡蓝小圆点依次上下跳），`_finish_line()` →
## READY（倒三角缓慢上下浮）。自然打完和被 `skip()` 都走 `_finish_line`，
## 所以两条路都会落到倒三角，不用额外处理。
##
## ⚠️ **提示只在 `OLD` 版面出现。** 2026-10-04 做全黑开场版式时它一度被整块
## 拿掉；现在加回来了，但 **`BLACK`（还没有背景的开场）那个画面故意不显示** ——
## 那时屏幕上只有两条白线，多一个会闪的小东西就破了留白。用户原话：「黑屏那段不加」。
##
## ⚠️ **开关只能走 `_set_hint_state()`，不能只写 `visible = false`。**
## `Indicator.set_state()` 自己会写 `visible`（HIDDEN 才关），直接设 visible
## 会在下一次 `play_line()` 里被当场覆盖回来（「看着关了其实没关」）。
## 所以关的时候是把它切到 `HIDDEN` 状态，切回 `OLD` 时再按 `_playing` 恢复。
##
## ⚠️ `Indicator` 仍然是**可选节点** —— 取用一律走 `get_node_or_null`，
## 场景里没有它就是 null（关掉提示 = 从场景里删掉那个节点，这个文件不用动）。
##
## 挂载点：`scenes/dialog_box.tscn` 的 `Dialog` 节点（子节点：
## Shade / Line / LineTop / LineBottom / Text / Name / Affil / Indicator / TypeSfx）。
##
## 【两套版面，Runtime 切】见 `Layout` / `set_layout()`：
##   * `BLACK`（默认）= 全黑底 + 上下两条白线。**还没有背景的开场**用这套。
##   * `OLD` = 旧版：底部一条半透明白线 + 自下而上的深蓝渐变 `Shade` + 名字/所属。
## **有背景之后就该是 `OLD`** —— `story_director._do_bg()` 负责在换背景时切过去。
## ⚠️ 两套的零件**同时躺在场景里**，靠 `visible` 和正文框位置区分，不是删掉哪一套。
##
## 【开场展开】`play_open_anim()` 把 `BLACK` 那两条白线从各自中点向两边展开；
## **展开期间打字机停住**，所以「线展完了才开始显字」是这个控件自己保证的，
## 驱动不用 await 等它。⚠️ **不在 `_ready()` 里自动跑** —— 时机见 `play_open_anim()`。

## 进程提示的状态枚举。**不用 `class_name`** —— 用 preload 当类型兼取值容器，
## 和别处对 `DialogBox` / `SceneFader` 的一贯用法一致。
const DialogIndicator := preload("res://scripts/dialog_indicator.gd")

## 两套版面。由 `set_layout()` 切，零件都在场景里（靠 `visible` / 框位置区分）。
enum Layout {
	## 过渡版：全黑底 + 上下两条白线（`LineTop` / `LineBottom`）。
	## 用于**还没有背景**的开场 —— 黑色画面上这两条线就是「文本框」。
	BLACK,
	## 旧版：底部一条半透明白线（`Line`）+ 自下而上的深蓝渐变（`Shade`）
	## + 名字 / 所属。**有背景图之后用这套**，也是用户说的「之前的效果」。
	OLD,
}

## 全局设置（2026-11-24）：文本速度倍率。**只借静态常量/静态值**，不是 autoload。
const GameSettings := preload("res://scripts/game_settings.gd")

## `BLACK` 的正文框 `(160,266)-(1120,458)`，高 192 —— 能放 4 行。
const TEXT_RECT_BLACK := Rect2(160.0, 266.0, 960.0, 192.0)
## `OLD` 的正文框 `(160,538)-(1120,622)`，**高只有 84**（放 2 行）。
## ⚠️ 两套高度差一倍多，切版面时**四个 offset 都要写**，只写上下会让高度跟着旧值走。
const TEXT_RECT_OLD := Rect2(160.0, 538.0, 960.0, 84.0)

## 正文默认字号（像素）。和 `scenes/dialog_box.tscn` 里 `Text` 节点的
## `theme_override_font_sizes/font_size` 一致 —— 改场景那个值要同步改这里。
const DEFAULT_TEXT_SIZE := 28

## 旁注（ruby）标记：`{牙嘞|孩子}` —— 正文只显示「牙嘞」，「孩子」用**小得多的字号**
## 架在它正上方。剧本里直接写在台词行里，解析在 `parse_ruby()`。
## 为什么用这一套而不是 `[...]` / `（...）`：台词里括号本来就多（`（投币）` 之类），
## 花括号在本作正文里不出现，不会误伤。
const RUBY_RE := "\\{([^{}|]+)\\|([^{}|]+)\\}"
## 旁注字号 = 正文字号 × 这个比例。2026-11-07 用户要求「字体要小很多」，0.42 ≈ 12px。
const RUBY_SCALE := 0.42
## 旁注底边相对正文行顶的微调（像素）：正值往下压。0 = 底边正好贴正文行顶。
const RUBY_LIFT := 0.0

## 名字和所属之间的间距（像素）。**改间距就改这一个数**，别人为去挪 Affil。
@export var gap: float = 18.0

## 打字速度（字/秒）。在 `Dialog` 节点的 Inspector 里直接调，不用改代码。
## 30 约合「十几字一句、一秒半播完」。设成 0 或负数 = 不用打字，直接显全句。
## 2026-11-01 用户说「全局文本播放速度调慢一些」：30 → 24（每字约 42ms，
## 比原来慢 25%）。嫌慢/快就改这一个数。
@export var chars_per_second: float = 24.0

## 两次打字音之间的最小间隔（秒）。理由见 `_tick()`。
@export var sfx_interval: float = 0.055

## 每次打字音的音高随机浮动比例（±）。**别改成 0**，理由见 `_tick()`。
@export var sfx_pitch_jitter: float = 0.05

## 开场「白线从中间往两边展开」的时长（秒）。**设成 0 = 不做这个动画。**
## ⚠️ 触发点是 `play_open_anim()`，**不是 `_ready()`** —— 场景刚加载时
## `SceneFader` 还是全黑的，动画会被黑幕整个吃掉、玩家什么都看不到。
@export var open_duration: float = 0.5

@onready var _text: Label = $Text
@onready var _name: Label = $Name
@onready var _affil: Label = $Affil
## `OLD` 版面那条半透明白线 / 那块深蓝渐变。**可选** —— 用 `get_node_or_null` 取，
## 场景里没有就是 null，`set_layout()` 会跳过（切不过去而已，不崩）。
@onready var _line_old: ColorRect = get_node_or_null("Line") as ColorRect
@onready var _shade: ColorRect = get_node_or_null("Shade") as ColorRect
## 进程提示节点。**可选** —— 场景里没有它就是 null（见文件头）。用 `as` 而不是
## 直接 `$Indicator`：后者在节点缺失时会 push_error 并留个 null 下来。
@onready var _hint: DialogIndicator = get_node_or_null("Indicator") as DialogIndicator
@onready var _type_player: AudioStreamPlayer = $TypeSfx

var _last_text := ""
var _playing := false
## 已经「吐」出多少个字。用 float 攒，取整后才写进 visible_characters ——
## 速度慢于一帧一个字时，整数累加会把不足 1 的部分每帧丢掉，永远吐不出来。
var _revealed := 0.0
## 打字音的冷却，单位秒。`> 0` 时不发声。
var _sfx_cool := 0.0
## `BLACK` 版面的两条白线。`_ready()` 里**按名字显式取**。
## ⚠️ **不再按 `Line` 前缀扫全部子节点** —— 场景里现在**同时**躺着旧版那条 `Line`，
## 前缀认不出「这条属于哪一套」，会把旧线也卷进开场展开动画里。
var _lines: Array[ColorRect] = []
## 当前版面（`Layout` 之一）。`-1` = 一次都还没应用过。
## **别把默认值直接写 `Layout.BLACK`** —— 那样 `_ready()` 里的 `set_layout(BLACK)`
## 会以为「已经是了」直接返回，第一次的框位置 / `visible` 就全落空。
var _layout: int = -1
## 开场展开动画还在跑。**打字机会等它**（见 `_advance()` / `skip()`）。
var _opening := false
## 快进模式。开着时正文**秒显**（不逐字吐、不响打字音）。
## 由 `scripts/story_director.gd` 的 `_toggle_fast_forward()` 切，见 `set_fast()`。
var _fast := false
## 当前这句的旁注：`[{start, len, text}, …]`，`start`/`len` 都是**去掉标记后的**
## 正文字符下标（和 `visible_characters` 同一套计数）。
var _ruby_specs: Array = []
## 每条旁注一个运行时创建的 `Label`（数量随台词变，所以不放进场景）。
var _ruby_labels: Array[Label] = []


func _ready() -> void:
	# 设置里的「文本播放速度」倍率：进来先读一次盘（幂等）。
	GameSettings.ensure_loaded()
	for n in ["LineTop", "LineBottom"]:
		var c: ColorRect = get_node_or_null(n) as ColorRect
		if c:
			_lines.append(c)
	_refit()
	set_layout(Layout.BLACK)


## 切版面。**返回是否真的换了** —— 调用方（`story_director._do_bg()`）靠它决定
## 要不要给对话框配一次淡入淡出：已经是对的那套就别白淡一遍。
##
## 三样**一起**动，少一样就是半吊子（线对了、字却跑到屏外那种）：
##   1. 两条白线 / 旧线 / `Shade` 的 `visible`
##   2. 正文框的矩形（两套的 y 和高度都不同，见上面两个常量）
##   3. 名字 / 所属的 `visible`（只有旧版显示）
func set_layout(mode: int) -> bool:
	if mode == _layout:
		return false
	_layout = mode
	var old: bool = mode == Layout.OLD

	for l in _lines:
		l.visible = not old
	# 旧版的零件是 `get_node_or_null` 取的，**缺了就是 null**，这里跳过不崩 ——
	# 这样把 `Line` / `Shade` 从场景里拿掉也不会连累开场那套。
	if _line_old:
		_line_old.visible = old
	if _shade:
		_shade.visible = old

	_set_text_rect(TEXT_RECT_OLD if old else TEXT_RECT_BLACK)
	_name.visible = old
	_affil.visible = old
	# 进程提示跟着版面走，见文件头。**两个方向都要写**：切到 `OLD` 时按当前
	# 是不是在打字恢复状态（否则从 `BLACK` 切回来它还是 HIDDEN，整章都不亮）；
	# 切到 `BLACK` 时收成 HIDDEN（只设 `visible = false` 不算数，理由见文件头）。
	if _hint:
		if old:
			_hint.set_state(DialogIndicator.State.TYPING if _playing
					else DialogIndicator.State.READY)
		else:
			_hint.set_state(DialogIndicator.State.HIDDEN)
	# 两套版面的正文框 y 差很多，旁注是**按行顶算的**，不跟着重算就会悬在半空。
	_position_ruby()
	return true


## 切进程提示的状态 —— **唯一的入口**。`BLACK` 版面直接吃掉这次切换，
## 于是「开场那三句不显示提示」这件事只在这一个地方决定。
func _set_hint_state(s: int) -> void:
	if _hint == null or _layout != Layout.OLD:
		return
	_hint.set_state(s)


## `@size` 用：临时改正文字号。`size <= 0` = 回默认（`DEFAULT_TEXT_SIZE`）。
##
## 只动 `Text` 一个 Label —— 名字 / 所属**不跟着放大**（喊话的人不该把「谁在喊」
## 也放大），正文框矩形也不动。所以放大后行高会变高：`OLD` 版面那 84px 只够
## **一行**，这个指令是给短促的一声喊用的，别拿它写长句。
func set_text_size(requested: int) -> void:
	var px: int = DEFAULT_TEXT_SIZE if requested <= 0 else requested
	_text.add_theme_font_size_override("font_size", px)


## 把正文框摆到给定矩形上。**四个 offset 全写** —— 只写上下的话，
## 高度会跟着上一套的值走（两套高度差一倍多，见 `TEXT_RECT_OLD` 的注释）。
func _set_text_rect(r: Rect2) -> void:
	_text.offset_left = r.position.x
	_text.offset_top = r.position.y
	_text.offset_right = r.position.x + r.size.x
	_text.offset_bottom = r.position.y + r.size.y


## 当前版面（`Layout` 之一）。调试 / 测试用。
func layout() -> int:
	return _layout


## 开场动画：白线从**各自的中点**往两边展开。由驱动调，见下面注释。
##
## ⚠️ **不放在 `_ready()` 里自动跑。** 本工程的进场都走 autoload `SceneFader`
## 的黑场，而它的淡入是**从场景 `_ready()` 那一刻**开始算的 —— 在 `_ready()` 起
## 动画的话，整段展开都发生在全黑幕布后面，玩家一个字都看不到，等黑幕散了线已
## 经是展开完的样子。所以必须由驱动在 `_fader.is_busy()` 转 false 之后调。
##
## 展开期间 `_advance()` 直接返回，**文字一个都不吐** —— 这就是
## 「彻底展开后才开始显示文字」。驱动**不用 await 等这个动画**。
##
## 没有 Line 子节点、或 `open_duration <= 0` 时直接返回，**什么都不改**。
func play_open_anim() -> void:
	if _lines.is_empty() or open_duration <= 0.0:
		return
	_opening = true
	# parallel：两条线（四个 offset 步）同时跑；不设的话会一条跑完再跑下一条。
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	# 缓出 —— 起步快、收尾慢，「唰」一下展开的手感来自这里。想匀速换 TRANS.LINEAR。
	tw.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	for l in _lines:
		var l0: float = l.offset_left
		var r0: float = l.offset_right
		# 折到自己的中点。**用 `(l0+r0)/2` 而不是 `size.x/2`** —— 不依赖布局有没有
		# 算好，而且以后线不居中时仍然是「从自己的中间展开」。
		var cx: float = (l0 + r0) * 0.5
		# 先手动折到中点：否则第一帧（tween 还没 step 过）会闪一下全宽。
		l.offset_left = cx
		l.offset_right = cx
		# `.from(cx)` 再显式钉一次起点。**不能只靠默认的「从当前值开始」** ——
		# 那样起值取的是 tween 真正开跑那一帧的值，比上面两行赋值晚一帧，多一层
		# 没必要的不确定；写死起点，动画结果只由这三个数决定。
		tw.tween_property(l, "offset_left", l0, open_duration).from(cx)
		tw.tween_property(l, "offset_right", r0, open_duration).from(cx)
	tw.finished.connect(_on_open_anim_finished)


func _on_open_anim_finished() -> void:
	_opening = false


func _process(delta: float) -> void:
	# 只在名字真的变了时重算。一帧一次短字符串比较，代价可以忽略，
	# 换来的是「谁把 Name.text 改掉都不会错位」—— 不做这个的话，对话管理器
	# 忘了调 set_speaker() 就会静默错位，而且只在长名字上才看得出来。
	if _name.text != _last_text:
		_refit()

	if _playing:
		_advance(delta)


## 打字机推进一步。
func _advance(delta: float) -> void:
	# 开场那两条线还在展开 —— 这一段**一个字都不吐**。
	# ⚠️ 放在最前面，**连冷却都不递减**：展开这 0.5 秒里不该有打字音。
	# 冷却保持 0，展开一结束第一个字就「嗒」出来。
	if _opening:
		return
	# 快进：整句直接显全，不走逐字那套。
	# ⚠️ **必须排在 `_opening` 之后** —— 开场那两条白线还在展开时照样一个字都不吐
	# （和逐字播同一个规矩，展开完的那一帧才落地）；排前面的话快进会把
	# 「展完了才显字」当场破功。
	# 也**排在冷却递减之前**：快进不响打字音，冷却没必要走。
	if _fast:
		_finish_line()
		return
	if chars_per_second <= 0.0:
		_finish_line()
		return

	# 冷却递减放在最前面，且**和「这帧有没有吐新字」无关** —— 挂在吐字分支里的话，
	# 打字速度一慢（一帧吐不出一个字）冷却就永远走不完，音效反而不响。
	if _sfx_cool > 0.0:
		_sfx_cool -= delta

	# 基准速度 × 设置里的倍率（1.0 = 不变）。倍率**每帧现读** ——
	# 设置面板开着时拖动，下一句立刻就能感觉到。
	_revealed += chars_per_second * GameSettings.text_speed_scale * delta
	# 总数用 `get_total_character_count()` 而不是 `text.length()`：后者数的是
	# 源码里的字符，和 Label 实际拿去排版的未必是同一套计数。
	var total: int = _text.get_total_character_count()
	if _revealed >= float(total):
		_finish_line()
		return

	var shown: int = int(_revealed)
	if shown > _text.visible_characters:
		_tick()
		_text.visible_characters = shown
		_update_ruby_visibility()


## 吐出一个字时的那一下「嗒」。三件事都不是随手写的：
##
## * **按时间拦，不按字数。** 30 字/秒 = 每 33ms 一个字，逐字发声会连成一片
##   电流声、根本听不出是「打字」。拦到 `sfx_interval`（默认 55ms ≈ 每秒 18 下）
##   才听得出「一个一个」。按时间拦还**和 `chars_per_second` 解耦** ——
##   以后调打字速度不用重配音效。
## * **每次随机变调 ±`sfx_pitch_jitter`。** 这是避免机关枪感的关键：音高完全
##   一样会听成蜂鸣，±5% 就变回「手上的动作」。改成 0 会立刻变得很假。
## * **`skip()` 不响。** 跳过走 `_finish_line()`，压根不经过 `_advance()`，
##   所以点一下跳完整句不会「嗒嗒嗒嗒」弹出一串。
func _tick() -> void:
	if _sfx_cool > 0.0 or _type_player.stream == null:
		return
	_sfx_cool = sfx_interval
	_type_player.pitch_scale = 1.0 + randf_range(-sfx_pitch_jitter, sfx_pitch_jitter)
	# `play()` 会给正在播的那个重新从头开始 —— 短音效正是要这个效果
	# （上一次还没播完就被下一个顶掉），所以只用一个播放器、不用池。
	_type_player.play()


# ===========================================================================
#  旁注（ruby）
# ===========================================================================

## 解析台词里的 `{基准|旁注}`。返回 `{text, rubies}`：
##   * `text`   —— 去掉标记后的干净正文（Label 打的是它）
##   * `rubies` —— `[{start, len, text}, …]`，`start` / `len` 是 `text` 里的字符下标
## 标记不成对（比如少个 `}`）时**原样保留**，不会吞台词。
static func parse_ruby(body: String) -> Dictionary:
	var re: RegEx = RegEx.create_from_string(RUBY_RE)
	var text: String = ""
	var rubies: Array = []
	var cursor: int = 0
	while true:
		var m: RegExMatch = re.search(body, cursor)
		if m == null:
			break
		text += body.substr(cursor, m.get_start() - cursor)
		var base: String = m.get_string(1)
		rubies.append({
			"start": text.length(),
			"len": base.length(),
			"text": m.get_string(2),
		})
		text += base
		cursor = m.get_end()
	text += body.substr(cursor)
	return {"text": text, "rubies": rubies}


## 只要干净正文（回顾面板 / 存档摘要用）。
static func strip_ruby(body: String) -> String:
	return str(parse_ruby(body)["text"])


## 按当前这句的 `_ruby_specs` 重建小字 Label。旧的一句已经销毁。
## 字号 / 颜色 / 描边都**从正文 Label 上抄**，这样 `@size` 放大喊话时旁注也跟着变。
func _rebuild_ruby() -> void:
	for l in _ruby_labels:
		l.queue_free()
	_ruby_labels.clear()
	if _ruby_specs.is_empty():
		return
	var font: Font = _text.get_theme_font("font")
	var text_px: int = _text.get_theme_font_size("font_size")
	var rsize: int = maxi(8, int(round(float(text_px) * RUBY_SCALE)))
	var outline: int = maxi(2, int(round(float(
			_text.get_theme_constant("shadow_outline_size")) * RUBY_SCALE)))
	for spec in _ruby_specs:
		var l: Label = Label.new()
		l.name = "Ruby"
		# 不吃饭点击 —— 旁注只是装饰，点到它也得算「点正文翻页」。
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.text = str(spec.get("text", ""))
		l.add_theme_font_override("font", font)
		l.add_theme_font_size_override("font_size", rsize)
		l.add_theme_color_override("font_color", _text.get_theme_color("font_color"))
		l.add_theme_color_override("font_shadow_color",
				_text.get_theme_color("font_shadow_color"))
		l.add_theme_constant_override("shadow_offset_x",
				_text.get_theme_constant("shadow_offset_x"))
		l.add_theme_constant_override("shadow_offset_y",
				_text.get_theme_constant("shadow_offset_y"))
		l.add_theme_constant_override("shadow_outline_size", outline)
		l.visible = false
		add_child(l)
		_ruby_labels.append(l)
	_position_ruby()


## 把每条旁注摆到基准字串的**正上方**。
##
## x 用 `Font.get_string_size(前缀)` 量出来（和 Label 同一个字体、同一个字号）。
## y = 正文行顶 − 旁注行高 + `RUBY_LIFT`，正好落在正文上方、名字行下方的空档里。
##
## ⚠️ **只按显式换行分行**（`\n`）。Label 的自动折行算不出「折在第几个字」，
##    所以旁注的基准字**必须留在同一段里**；跨自动折行时 x 会偏（目前没有这种用法）。
func _position_ruby() -> void:
	if _ruby_labels.is_empty():
		return
	var font: Font = _text.get_theme_font("font")
	var text_px: int = _text.get_theme_font_size("font_size")
	var line_h: float = font.get_height(text_px)
	var full: String = _text.text
	for i in _ruby_labels.size():
		var spec: Dictionary = _ruby_specs[i]
		var start: int = int(spec.get("start", 0))
		var prefix: String = full.substr(0, start)
		var lines: int = prefix.count("\n")
		var nl: int = prefix.rfind("\n")
		if nl >= 0:
			prefix = prefix.substr(nl + 1)
		var base_w: float = font.get_string_size(
				full.substr(start, int(spec.get("len", 0))),
				HORIZONTAL_ALIGNMENT_LEFT, -1, text_px).x
		var rsize: int = _ruby_labels[i].get_theme_font_size("font_size")
		var ruby_w: float = font.get_string_size(
				str(spec.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, rsize).x
		# 居中压在基准词上（日文 ruby 的排法）；基准词比旁注还窄时不往左冒。
		var x: float = _text.offset_left + font.get_string_size(
				prefix, HORIZONTAL_ALIGNMENT_LEFT, -1, text_px).x
		x += maxf(0.0, (base_w - ruby_w) * 0.5)
		var rh: float = font.get_height(rsize)
		var y: float = _text.offset_top + float(lines) * line_h - rh + RUBY_LIFT
		_ruby_labels[i].position = Vector2(x, y)


## 打字机吐到基准字串的最后一个字时，旁注才露出来。
## `visible_characters == -1` = 全显（`_finish_line()` 写的），也要算「已经露出来」。
func _update_ruby_visibility() -> void:
	var shown: int = _text.visible_characters
	for i in _ruby_labels.size():
		var spec: Dictionary = _ruby_specs[i]
		var end: int = int(spec.get("start", 0)) + int(spec.get("len", 0))
		_ruby_labels[i].visible = shown < 0 or shown >= end


## 播一句正文。说话人不动 —— 要连人一起换用 `show_line()`。
func play_line(body: String) -> void:
	var parsed: Dictionary = parse_ruby(body)
	_ruby_specs = parsed["rubies"]
	_text.text = str(parsed["text"])
	_rebuild_ruby()
	_revealed = 0.0
	_text.visible_characters = 0
	_playing = true
	# 归零冷却，让新的一句**第一个字就响**；不归零的话上一句结尾的余冷会带过来。
	_sfx_cool = 0.0
	_set_hint_state(DialogIndicator.State.TYPING)


## 换人 + 播正文，一步到位。驱动该调的是这个。`color` 见 `set_speaker()`。
func show_line(body: String, speaker: String, affiliation: String = "",
		color: Variant = null) -> void:
	set_speaker(speaker, affiliation, color)
	play_line(body)


## 跳过打字，直接显全句。没在播就什么都不做。
##
## ⚠️ 展开动画期间**故意吃掉这一下**（什么都不做）—— 否则白线才展到一半，
## 玩家点一下就把整句话一次性糊上去，「展完了才显字」当场破功。
##
## 注意这里**不能顺手让 `is_playing()` 在展开期间也返回 false**：
## 返回 false 的话驱动会把这一下当成「翻页」，直接跳到下一句指令，
## 整句台词连字都还没显就被跳过了 —— 比不拦截还糟。
func skip() -> void:
	if _opening:
		return
	if _playing:
		_finish_line()


## 切快进模式。开着时**下一帧**就把整句显全 —— 不是「立刻」，
## 因为落地那一下走的是 `_advance()`（见那里为什么不能图省事直接在这里显）。
##
## 因此有两个白拿的好处，别绕过它去自己写 `visible_characters = -1`：
##   * **正在打的那一句**开了快进会当场补完（下一个 `_advance()` 就 `_finish_line()`）
##   * **开场展开动画期间**开快进不会提前显字（`_opening` 那道闸还在前面）
##
## 由 `story_director` 持有开关状态，这里只负责表现。
func set_fast(on: bool) -> void:
	_fast = on


## 快进开着吗。调试 / 测试用。
func is_fast() -> bool:
	return _fast


## 还在打字吗。驱动靠它分流「这一下点击是跳过还是翻页」。
## 展开期间**照样返回 true** —— 理由见 `skip()`。
func is_playing() -> bool:
	return _playing


## 一句到底了。自然打完和被跳过都走这儿。
func _finish_line() -> void:
	_playing = false
	# -1 = 全显。**别写成上面的 total** —— 写死一个具体数字的话，下一句更短时
	# 就有机会卡在旧数字上；-1 永远对。
	_text.visible_characters = -1
	_update_ruby_visibility()
	_set_hint_state(DialogIndicator.State.READY)
	# 已经在响的那一下**故意不停**：才 40~95ms，硬切反而有一声「啪」。
	# 让它自然收尾比截断干净。


# ---- 排版 ----

## 设当前说话人和所属。台词管理器设完文本后调它。`show_line()` 会替你调。
## 不调也能跟上（见 `_process`），但显式调用语义更清楚。
##
## `color` = 角色名的显示颜色（`Color`）。传 `null` = **用主题默认色** ——
## 这里会 `remove_theme_color_override`，所以上一个角色的颜色不会粘到下一个身上。
func set_speaker(speaker: String, affiliation: String = "",
		color: Variant = null) -> void:
	_name.text = speaker
	_affil.text = affiliation
	if typeof(color) == TYPE_COLOR:
		_name.add_theme_color_override("font_color", color)
	else:
		_name.remove_theme_color_override("font_color")
	_refit()


## 把所属推到名字右边。名字左边缘留在编辑器里摆好的位置（= 和对话框线左端对齐）。
func _refit() -> void:
	_last_text = _name.text
	_affil.position.x = _name.position.x + text_width(_name) + gap


## 一段文字在某个 Label 当前字体 / 字号下的**排版宽度**（含右侧字距）。
##
## 这是唯一可靠的量法。按「字数 × 字号」估会差几个百分点 —— 实测
## `45宝翠园`@28 估出来 115px、实际 117px，而这个界面里差 5px 就从
## 「刚好」变成「挤成一坨」（第一版所属和名字之间只剩 6px）。
##
## ⚠️ `get_string_size` 的签名是 `(text, alignment, width, font_size)`，
## 第三参 `-1` = **不限宽**。传了宽度就会按那个宽度折行，量到的是折行后的
## 宽度，在长名字上会得到偏小的错值。
func text_width(l: Label) -> float:
	var f: Font = l.get_theme_font("font")
	var fs: int = l.get_theme_font_size("font_size")
	return f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
