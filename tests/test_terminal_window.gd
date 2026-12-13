@tool
extends McpTestSuite
## `terminal_window.gd` 的单测。
##
## 只钉**纯字符串**那两件 —— 点动画的三拍循环和命令行进度条的拼法。
## 打开 / 淡入 / 计时这些靠肉眼看，拼错了在截图上一眼就露馅；
## 但「进度条只在跑完那一刻满格」「`0.0MB` 前面不该有空格」这类细节
## 肉眼扫过去不会注意，所以在这里固定住。

const Term := preload("res://scripts/terminal_window.gd")


func suite_name() -> String:
	return "terminal_window"


# ---- Waiting missions... 的三拍 ----

func test_dots_go_one_two_three() -> void:
	assert_eq(Term.dots_text("Waiting missions", 1), "Waiting missions.")
	assert_eq(Term.dots_text("Waiting missions", 2), "Waiting missions..")
	assert_eq(Term.dots_text("Waiting missions", 3), "Waiting missions...")


func test_dots_clamped() -> void:
	# 越界的 n 不该拼出四个点（`_process()` 里算错一拍就会露出来）。
	assert_eq(Term.dots_text("x", 0), "x")
	assert_eq(Term.dots_text("x", 4), "x...")
	assert_eq(Term.dots_text("x", -1), "x")


# ---- 进度条 ----

func test_progress_zero_starts_empty() -> void:
	# 刚出现时（用户要求「下面不要开始读条」的那 3 秒）必须是空的。
	assert_eq(Term.progress_text(0.0, 249.2, 4), "0.0MB|[░░░░]|249.2MB")


func test_progress_full_ends_solid() -> void:
	assert_eq(Term.progress_text(249.2, 249.2, 4), "249.2MB|[████]|249.2MB")


func test_progress_half_is_half() -> void:
	# 24 格的一半 = 12 实 + 12 空；不四舍五入偏一格。
	var s: String = Term.progress_text(124.6, 249.2, 24)
	assert_eq(s.count("█"), 12)
	assert_eq(s.count("░"), 12)


func test_progress_never_overflows() -> void:
	# 浮点累加可能让 cur 略微越过 total —— 条子不能变成 25 格。
	var s: String = Term.progress_text(300.0, 249.2, 24)
	assert_eq(s.count("█"), 24)
	assert_eq(s.count("░"), 0)


func test_progress_zero_total_does_not_divide() -> void:
	# `total=0` 是错的写法，但不能除出 inf / nan 把 Label 弄崩。
	var s: String = Term.progress_text(0.0, 0.0, 4)
	assert_eq(s.count("█"), 0)
	assert_eq(s.count("░"), 4)


# ---- 完成提示另起一行（2026-11-07 用户要求） ----

func test_done_goes_on_its_own_line() -> void:
	# `@term progress … done=success!`：条子一行、`success!` 一行。
	# 挤在同一行会把右边顶出面板 —— 这不是样式偏好，是布局会坏。
	var out: Array[String] = Term.progress_done_lines(10.0, 10.0, 4, "success!")
	assert_eq(out.size(), 2)
	assert_eq(out[0], "10.0MB|[████]|10.0MB")
	assert_eq(out[1], "success!")


func test_done_empty_adds_no_line() -> void:
	assert_eq(Term.progress_done_lines(10.0, 10.0, 4, "").size(), 1)


# ---- 倒计时（2026-11-08：重启提示 → 10 秒 → 摩斯小游戏） ----

func test_countdown_starts_at_total() -> void:
	# 刚出现时两边都是 10.0s，左边之后每 0.1s 掉一格。
	assert_eq(Term.countdown_text(10.0, 10.0), "Continue in 10.0s / 10.0s")


func test_countdown_keeps_one_decimal() -> void:
	# 一定是 `X.Xs`——少一位小数会让行宽跳动。
	assert_eq(Term.countdown_text(3.2, 10.0), "Continue in 3.2s / 10.0s")


func test_countdown_never_negative() -> void:
	# 浮点累加可能略微越过 dur；显示 `-0.1s` 就露馅了。
	assert_eq(Term.countdown_text(-0.1, 10.0), "Continue in 0.0s / 10.0s")


# ---- 计数器（2026-11-08：input files 0 / 3785） ----

func test_counter_text_format() -> void:
	# 数字两边各一个空格、斜杠两边各一个空格 —— 用户给的格式。
	assert_eq(Term.counter_text("input files", 0, 3785), "input files 0 / 3785")
	assert_eq(Term.counter_text("input files", 1229, 3785), "input files 1229 / 3785")


# ---- RichTextLabel 转义 ----

func test_bbcode_brackets_escaped() -> void:
	# 进度条的 `|[…` 里有方括号；不转义会被 RichTextLabel 当标签吃掉。
	assert_eq(Term.escape_bbcode("0.0MB|[██]|"), "0.0MB|[lb]██]|")
