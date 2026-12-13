extends Control
## 剧情里的「终端窗口」：四周纯黑留边 + 中间灰黑面板 + 等宽字体的一屏命令行内容。
##
## 只管**把内容画出来**（开 / 关 / 加行 / 点动画 / 进度条）；剧本怎么编排在
## `story_director._do_term()`，时间点和文案全在正文里。
##
## 【为什么是一整块 Control 盖上去】用户要的「切换背景」其实就是这个窗口：
## 上下各留 1/8、左右各留 1/6 的**纯黑**边把原场景完全遮住，中间那块**灰黑**
## 才是内容区。所以它不需要真的去换 BG 素材，`@term open` 就是「切到电脑画面」。
##
## ⚠️ `mouse_filter` 必须一路 IGNORE（见场景文件）：剧情还要靠点击往下走，
##    这块全屏控件要是吃掉点击，终端一开就翻不了页了。
##
## 【字体】用系统等宽字体（Cascadia Mono → Consolas → Courier New），
## 也就是 Windows Terminal / cmd 那套；找不到时由系统回落。

## 进度条默认宽度（字符数）。命令行那种 `100%|████░░|` 的形状。
const DEFAULT_BAR_WIDTH := 24
## 点动画的节拍（秒）：`.` → `..` → `...` → 回到 `.`。
const DOTS_STEP := 0.4
## 进度条刷新间隔（秒）。20 秒的下载刷 50ms 一次足够顺，
## 又不会每帧重排一次 Label。
const PROGRESS_STEP := 0.05
## `input files` 计数器的非线性指数：越大越「前快后慢」。
const EASE_POW := 2.5

@onready var _text: RichTextLabel = $Pane/Text

## 屏幕上的行（一次一行，按顺序往下堆）。
var _lines: Array[String] = []
## 和 `_lines` **平行**的每行颜色。`COLOR_DEFAULT`（alpha=0）表示用主题默认色。
## 之所以要单独一条数组：`Text` 是 RichTextLabel，颜色只能写在 bbcode 里，
## 而原始文案要留给存档 / 转义，不能直接拼标签。
var _colors: Array[Color] = []

## 颜色哨兵：alpha=0 = 「不指定，用主题默认色」。
const COLOR_DEFAULT := Color(0, 0, 0, 0)
## `@term error` 的淡红色（和摩斯小游戏的失败红同一档）。
const COLOR_ERROR := Color(1.0, 0.55, 0.55, 1.0)
## 哪一行正在做点动画（-1 = 没有）。动画在 `_process()` 里跑，
## 所以导演 `@wait 5` 的那 5 秒里点照样在循环。
var _dots_line := -1
## 点动画的正文（**已经去掉结尾的点**），每一拍重新拼 `n` 个点。
var _dots_base := ""
var _dots_t := 0.0
var _dots_n := 1


func _ready() -> void:
	visible = false
	set_process(false)


# ===========================================================================
#  开关
# ===========================================================================

## 打开窗口并清空。`dur > 0` 时淡入（`@term open dur=0.5`）。
func open(dur: float = 0.0) -> void:
	visible = true
	clear()
	modulate.a = 1.0
	if dur > 0.0:
		modulate.a = 0.0
		var tw: Tween = create_tween()
		tw.tween_property(self, "modulate:a", 1.0, dur).set_trans(Tween.TRANS_SINE)
		await tw.finished


## 关掉窗口并清空 —— 下次打开是干净的。
func close() -> void:
	visible = false
	clear()


## 只清内容，不动可见性。
func clear() -> void:
	_lines.clear()
	_colors.clear()
	_stop_dots()
	_refresh()


## 追加一行并返回它的下标（进度条 / 倒计时需要之后原地改写这一行）。
func _push_line(s: String, c: Color = COLOR_DEFAULT) -> int:
	_lines.append(s)
	_colors.append(c)
	return _lines.size() - 1


# ===========================================================================
#  加行
# ===========================================================================

## 普通一行：原样显示，**没有打字机**（终端输出本来就该是「刷」出来的）。
func add_line(s: String) -> void:
	add_line_colored(s, COLOR_DEFAULT)


## 同上，但整行染一个颜色（`@term error` 的淡红等）。
func add_line_colored(s: String, c: Color) -> void:
	_stop_dots()
	_push_line(s, c)
	_refresh()


## 带循环点的一行：`Waiting missions...` 的点点点会一直循环，
## 直到下一行开始（或 `clear()`）。
## ⚠️ 传进来的正文末尾那串 `.` 会被剥掉 —— 否则会变成 `Waiting missions........`。
func add_dots_line(s: String) -> void:
	_stop_dots()
	_dots_base = s.strip_edges().rstrip(".")
	_dots_n = 1
	_dots_line = _push_line(dots_text(_dots_base, _dots_n))
	_refresh()
	_sync_process()


## 进度条：一开始就把 `0.0MB|[░░…]|总` 摆上去，之后每 `PROGRESS_STEP` 秒更新。
## 走完把左边补到 `total`，`done`（如 `success!`）**另起一行** ——
## 和条子挤在同一行会把右边顶出面板（2026-11-07 用户看着说「success 要另起一行」）。
##
## ⚠️ 用 `create_timer(…, false)`：暂停菜单打开时下载也得停住，
##    默认的 `process_always = true` 会让它在黑糊糊的菜单背后跑完。
func play_progress(total: float, dur: float, done: String,
		width: int = DEFAULT_BAR_WIDTH) -> void:
	_stop_dots()
	var idx: int = _push_line(progress_text(0.0, total, width))
	_refresh()

	if dur <= 0.0:
		_finish_progress(idx, total, total, width, done)
		return

	var t: float = 0.0
	while t < dur:
		await get_tree().create_timer(PROGRESS_STEP, false).timeout
		t += PROGRESS_STEP
		var k: float = clampf(t / dur, 0.0, 1.0)
		_lines[idx] = progress_text(total * k, total, width)
		_refresh()
	_finish_progress(idx, total, total, width, done)


func _finish_progress(idx: int, cur: float, total: float, width: int, done: String) -> void:
	var out: Array[String] = progress_done_lines(cur, total, width, done)
	_lines[idx] = out[0]
	# `success!` 另起一行。⚠️ 这里只 append、不动 `idx` —— 进度条那一行保持原样。
	for i in range(1, out.size()):
		_push_line(out[i])
	_refresh()


# ===========================================================================
#  计数器（`input files 0 / 3785`）
# ===========================================================================

## 数字涨到 `total` 的两段式观感：
##   · **非线性**：`1-(1-k)^EASE_POW` —— 开头涨得快，越接近末尾越慢，像在读盘；
##   · **卡顿**：跨过 `stall_at`（如 1229）时数字停住 `stall` 秒再继续。
##     ⚠️ `stall` 秒**不计入** `dur`（卡顿时不推进 `t`，否则数字会跳一下），
##     所以实际总时长是 `dur + stall`。
## 走满后自动追加一行 `done`（默认 `success!`）。
func play_counter(total: int, dur: float, done: String = "success!",
		prefix: String = "input files", stall_at: int = -1,
		stall: float = 0.0) -> void:
	_stop_dots()
	var tot: int = maxi(total, 1)
	var idx: int = _push_line(counter_text(prefix, 0, tot))
	_refresh()

	var do_stall: bool = stall_at > 0 and stall_at < tot and stall > 0.0
	var cur: int = 0
	var t: float = 0.0
	var stall_left: float = 0.0
	while cur < tot:
		await get_tree().create_timer(PROGRESS_STEP, false).timeout
		if stall_left > 0.0:
			# 卡住：数字不动，`t` 也不推进 —— 否则 k 继续走会让数字跳一下。
			stall_left -= PROGRESS_STEP
			continue
		t += PROGRESS_STEP
		var k: float = clampf(t / dur, 0.0, 1.0) if dur > 0.0 else 1.0
		var next: int = int(round(float(tot) * (1.0 - pow(1.0 - k, EASE_POW))))
		if do_stall and next >= stall_at and cur < stall_at:
			do_stall = false
			cur = stall_at
			stall_left = stall
		else:
			cur = clampi(maxi(cur, next), 0, tot)
		_lines[idx] = counter_text(prefix, cur, tot)
		_refresh()

	_lines[idx] = counter_text(prefix, tot, tot)
	_refresh()
	if not done.is_empty():
		_push_line(done)
		_refresh()


# ===========================================================================
#  倒计时
# ===========================================================================

## 倒计时行：`Continue in 10.0s / 10.0s` —— 左边每 `PROGRESS_STEP` 秒掉 0.1，
## 掉到 `0.0s` 时返回（剧本紧接着 `@morse`，看起来就是「时间一到直接切进小游戏」）。
## 斜杠右边是**开始时的总时长**，固定不动。
##
## ⚠️ 和进度条一样用 `create_timer(…, false)`：暂停菜单打开时倒计时也得停住。
## ⚠️ `total` 不跟着快进缩放 —— 快进时真实等待变短，但屏幕上仍该写 10.0s。
func play_countdown(dur: float, total: float = -1.0) -> void:
	_stop_dots()
	var tot: float = dur if total < 0.0 else total
	var idx: int = _push_line(countdown_text(tot, tot))
	_refresh()
	if dur <= 0.0:
		return

	var t: float = 0.0
	while t < dur:
		await get_tree().create_timer(PROGRESS_STEP, false).timeout
		t += PROGRESS_STEP
		_lines[idx] = countdown_text(maxf(dur - t, 0.0), tot)
		_refresh()


# ===========================================================================
#  点动画
# ===========================================================================

func _process(delta: float) -> void:
	if _dots_line < 0 or _dots_line >= _lines.size():
		return
	_dots_t += delta
	if _dots_t < DOTS_STEP:
		return
	_dots_t = 0.0
	_dots_n = (_dots_n % 3) + 1
	_lines[_dots_line] = dots_text(_dots_base, _dots_n)
	_refresh()


func _stop_dots() -> void:
	_dots_line = -1
	_dots_base = ""
	_dots_t = 0.0
	_dots_n = 1
	_sync_process()


func _sync_process() -> void:
	set_process(visible and _dots_line >= 0)


func _refresh() -> void:
	if _text == null:
		return
	var parts: PackedStringArray = []
	for i in _lines.size():
		var s: String = escape_bbcode(_lines[i])
		var c: Color = _colors[i] if i < _colors.size() else COLOR_DEFAULT
		if c.a > 0.0:
			parts.append("[color=#%s]%s[/color]" % [c.to_html(false), s])
		else:
			parts.append(s)
	_text.text = "\n".join(parts)


## 终端文案里可能出现 `[`（进度条 `|[…`、正文随手打的方括号）。
## 换了 RichTextLabel 之后这些会被当 bbcode 标签吃掉，所以统一转成 `[lb]`。
static func escape_bbcode(s: String) -> String:
	return s.replace("[", "[lb]")


# ===========================================================================
#  存档
# ===========================================================================

## 进存档快照。终端**也是画面的一部分** —— 不存的话，在终端开着的时候存档、
## 读回来会变成一个空荡荡的走廊。
func to_dict() -> Dictionary:
	# 颜色存成 `"rrggbb"`，哨兵（默认色）存空串 —— JSON 里别塞 Color 对象。
	var cols: Array[String] = []
	for c: Color in _colors:
		cols.append("" if c.a <= 0.0 else c.to_html(false))
	return {
		"visible": visible,
		"lines": _lines.duplicate(),
		"colors": cols,
		"dots_line": _dots_line,
		"dots_base": _dots_base,
		"dots_n": _dots_n,
	}


## 读档：**瞬时**摆回去，不重播动画。老存档没有这个键就是空字典。
func restore(d: Dictionary) -> void:
	_lines.clear()
	for s: Variant in d.get("lines", []):
		_lines.append(str(s))
	# 老存档没有 `colors` —— 全部落回默认色。
	_colors.clear()
	var cols: Array = d.get("colors", [])
	for i in _lines.size():
		var v: String = "" if i >= cols.size() else str(cols[i])
		_colors.append(COLOR_DEFAULT if v.is_empty() else Color.from_string(v, COLOR_DEFAULT))
	_dots_line = int(d.get("dots_line", -1))
	_dots_base = str(d.get("dots_base", ""))
	_dots_n = clampi(int(d.get("dots_n", 1)), 1, 3)
	visible = bool(d.get("visible", false))
	modulate.a = 1.0
	_refresh()
	_sync_process()


# ===========================================================================
#  纯函数（单测直接对拍）
# ===========================================================================

## `base` + `n` 个点。点动画就靠它每拍重拼。
static func dots_text(base: String, n: int) -> String:
	return base + ".".repeat(clampi(n, 0, 3))


## `Continue in 3.2s / 10.0s` —— 左边夹到 0，别显示负时间。
## 斜杠右边是开始时的总时长，固定不动。
static func countdown_text(left: float, total: float) -> String:
	return "Continue in %.1fs / %.1fs" % [maxf(left, 0.0), total]


## `input files 1229 / 3785` —— 前缀 + 已读 / 总数。
static func counter_text(prefix: String, cur: int, total: int) -> String:
	return "%s %d / %d" % [prefix, cur, total]


## `0.0MB|[████░░░░]|249.2MB` —— 左边已下载、右边总量，中间是字符进度条。
## 用满块/浅块（`█`/`░`）而不是 ASCII 的 `#`/`-`，在等宽字体里才能拼成连续的条。
static func progress_text(cur: float, total: float, width: int = DEFAULT_BAR_WIDTH) -> String:
	var w: int = maxi(1, width)
	var k: float = 0.0 if total <= 0.0 else clampf(cur / total, 0.0, 1.0)
	var filled: int = int(round(float(w) * k))
	return "%.1fMB|[%s%s]|%.1fMB" % [cur, "█".repeat(filled), "░".repeat(w - filled), total]


## 读条跑完时的**结果行**：第一条是满格的条子，`done` 非空时**再单独一行**。
## ⚠️ 挤成一行会把右边顶出面板（2026-11-07 用户要求 `success!` 另起一行）。
static func progress_done_lines(cur: float, total: float, width: int,
		done: String) -> Array[String]:
	var out: Array[String] = [progress_text(cur, total, width)]
	if not done.is_empty():
		out.append(done)
	return out
