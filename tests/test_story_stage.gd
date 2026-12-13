@tool
extends McpTestSuite
## `story_stage.gd` 的单测。
##
## 现在只覆盖一件事：**`@shake` 的幅度序列**（`shake_amps()`）。
## 抖动本身没法在单测里「看」，但「抖几下、幅度是不是越来越小」是**纯算术**，
## 抽成静态函数就是为了在这里钉死 —— 摆数差一（3 趟只抖了 2 趟）、衰减写反
## （越抖越大）这类错，光看动画只会觉得「好像有点怪」，不会想到是序列算错了。

const Stage := preload("res://scripts/story_stage.gd")

const EPS := 0.0001


func suite_name() -> String:
	return "story_stage"


func _near(a: float, b: float, what: String) -> void:
	assert_true(absf(a - b) <= EPS, "%s：实得 %.4f，期望 %.4f" % [what, a, b])


# ---- 幅度序列的形状 ----

func test_one_cycle_is_two_swings() -> void:
	# 「抖一下」= 往一边 + 往另一边 = 2 摆（之后还有一段回原位，但不是摆）。
	assert_eq(Stage.shake_amps(1.0, 1, 0.5).size(), 2)


func test_three_cycles_is_six_swings() -> void:
	# 用户要的「左右循环三次」= 3 趟 × 2 摆 = 6 摆。
	assert_eq(Stage.shake_amps(1.0, 3, 0.72).size(), 6)


func test_first_swing_is_the_base_amplitude_times_strength() -> void:
	_near(Stage.shake_amps(1.0, 1, 0.5)[0], Stage.SHAKE_BASE_AMP, "strength=1.0 的第一摆")
	# 剧本里写的是 `strength=0.8`（GZ 的入场抖）
	_near(Stage.shake_amps(0.8, 3, 0.72)[0], Stage.SHAKE_BASE_AMP * 0.8, "strength=0.8 的第一摆")


func test_amplitude_always_shrinks() -> void:
	# 「幅度越来越小」—— 这条是这个功能的存在理由，用**剧本里的实际参数**验。
	var amps: Array[float] = Stage.shake_amps(0.8, 3, 0.72)
	for k in range(1, amps.size()):
		assert_true(amps[k] < amps[k - 1],
				"第 %d 摆(%.2f) 必须小于第 %d 摆(%.2f)" % [k, amps[k], k - 1, amps[k - 1]])


func test_amplitude_decays_geometrically() -> void:
	# 每摆 = 上一摆 × decay（不是线性递减）—— 尾巴收得比线性快，不显得拖。
	var amps: Array[float] = Stage.shake_amps(1.0, 3, 0.72)
	for k in range(1, amps.size()):
		_near(amps[k], amps[k - 1] * 0.72, "第 %d 摆的衰减比" % k)


func test_chapter01_shake_numbers() -> void:
	# 把 `story/chapter01.txt` 那一行 `@shake gz axis=x strength=0.8 dur=0.52 cycles=3 decay=0.72`
	# 的实际摆幅念出来（设计像素）—— 肉眼看动画时拿这组数对拍。
	# 34 × 0.8 = 27.2 → ×0.72 逐摆：27.2 19.58 14.10 10.15 7.31 5.26
	var amps: Array[float] = Stage.shake_amps(0.8, 3, 0.72)
	var want: Array[float] = [27.2, 19.58, 14.1, 10.15, 7.31, 5.26]
	assert_eq(amps.size(), want.size())
	for k in want.size():
		assert_true(absf(amps[k] - want[k]) <= 0.01,
				"第 %d 摆：实得 %.2f，期望 %.2f" % [k, amps[k], want[k]])


# ---- 边界的兜底（剧本里可能写错，不能崩）----

func test_zero_or_negative_cycles_falls_back_to_one() -> void:
	# `cycles=0` / `cycles=-1` 都当 1 趟处理 —— 宁少抖不抖，不要抖半个。
	assert_eq(Stage.shake_amps(1.0, 0, 0.5).size(), 2)
	assert_eq(Stage.shake_amps(1.0, -3, 0.5).size(), 2)


func test_missing_decay_falls_back_to_the_default() -> void:
	# 导演在不写 `decay=` 时传的是 -1 —— 此时用 `SHAKE_DECAY`，不是「不衰减」。
	var amps: Array[float] = Stage.shake_amps(1.0, 3, -1.0)
	_near(amps[1], amps[0] * Stage.SHAKE_DECAY, "默认 decay 应等于 SHAKE_DECAY")


func test_decay_of_one_keeps_every_swing_equal() -> void:
	# 上界：`decay=1.0` 是允许的（等幅振荡，不是「越来越小」但也不是错的）。
	var amps: Array[float] = Stage.shake_amps(1.0, 3, 1.0)
	for a: float in amps:
		_near(a, Stage.SHAKE_BASE_AMP, "decay=1.0 应当等幅")


# ---- 「没写 `dur=` 时该用多长」的查询口（`default_dur_for`）----
#
# ⚠️ 存在的理由：**快进**要缩「动作时长」，而哨兵 `-1` 本身没法缩 ——
# 缩了还是负数，stage 那边照样用自己那套没缩过的默认值，于是
# 「快进开着，立绘还在慢慢淡 0.7 秒」。所以 `story_director._dur()` 先拿这里的
# 默认值、再乘 `FF_TIME_SCALE`。默认值问错了**不报错**，只是快进看着不干脆。

func test_slide_ease_inout_matches_move_curve() -> void:
	# `@show … ease=inout` 的唯一用途 = 和 `@move` 走**同一条曲线**，
	# 好让两条位移「看起来一起走完」。这里把两边的数钉死，别哪天各改一边。
	assert_eq(Stage.slide_ease("inout"), [Tween.TRANS_SINE, Tween.EASE_IN_OUT])
	assert_eq(Stage.slide_ease("INOUT"), [Tween.TRANS_SINE, Tween.EASE_IN_OUT])
	assert_eq(Stage.slide_ease(""), [Tween.TRANS_QUINT, Tween.EASE_OUT], "不写 = 老手感")
	assert_eq(Stage.slide_ease("nonsense"), [Tween.TRANS_QUINT, Tween.EASE_OUT])


func test_focus_none_is_recognized() -> void:
	# `@show … focus=none` = 不抢焦点：几个人一起淡进来时不想出现「谁亮谁暗」。
	# 认错的话表现是「静默没生效」—— 一条 show 把刚上场的另一个人压暗，
	# 光看画面只会觉得「怎么有个人是暗的」，不会想到是关键字没认。
	for t: String in ["none", "off", "0", "no", "不", " NONE "]:
		assert_false(Stage.focus_wanted(t), "`%s` 该被认成「不抢焦点」" % t)
	for t: String in ["", "1", "on", "yes", "garbage"]:
		assert_true(Stage.focus_wanted(t), "`%s` 该走默认（抢焦点）" % t)


func test_focus_codes_splits_combo_speaker() -> void:
	# `GZ&EY: ？？？` —— 组合说话人要**两个人都保持常亮**。
	# 不拆的话这个码在台上找不到对应立绘，`_apply_focus` 会把所有人一起压暗，
	# 那句同声台词就是黑着脸说的（画面上只像是「没生效」，不会报错）。
	assert_eq(Stage.focus_codes("GZ&EY"), PackedStringArray(["GZ", "EY"]))
	assert_eq(Stage.focus_codes(" GZ & ey "), PackedStringArray(["GZ", "EY"]), "空格随意、大小写不敏感")
	assert_eq(Stage.focus_codes("GZ"), PackedStringArray(["GZ"]))
	assert_eq(Stage.focus_codes("GZ&GZ"), PackedStringArray(["GZ"]), "重复的只留一个")
	assert_eq(Stage.focus_codes(""), PackedStringArray([]))


func test_default_dur_for_show_follows_enter() -> void:
	# `show_char` 按 `enter` 分走两套时长，这个查询口必须跟着分 ——
	# 不分的话 `@show gz left enter=slide` 会被按淡入的 0.7 秒算。
	var s: Stage = Stage.new()
	_near(s.default_dur_for("show", "slide"), s.slide_dur, "slide 入场")
	_near(s.default_dur_for("show", "fade"), s.fade_dur, "淡入入场")
	_near(s.default_dur_for("show"), s.fade_dur, "`enter` 缺省 = 淡入")
	s.free()


func test_default_dur_for_covers_every_timed_op() -> void:
	var s: Stage = Stage.new()
	_near(s.default_dur_for("move"), s.move_dur, "@move")
	_near(s.default_dur_for("shake"), s.shake_dur, "@shake")
	_near(s.default_dur_for("nudge"), s.nudge_dur, "@nudge")
	_near(s.default_dur_for("hide"), s.slide_dur, "@hide")
	_near(s.default_dur_for("clear"), s.slide_dur, "@clear")
	_near(s.default_dur_for("zoom"), s.zoom_dur, "@zoom")
	s.free()


func test_default_dur_for_unknown_op_is_zero_not_a_crash() -> void:
	# `@focus` / `@dim` 这些**没有时长**的指令不该炸。返回 0 = 硬切。
	var s: Stage = Stage.new()
	_near(s.default_dur_for("focus"), 0.0, "无时长的指令")
	_near(s.default_dur_for(""), 0.0, "空 op")
	s.free()
