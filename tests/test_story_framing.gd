@tool
extends McpTestSuite
## `story_framing.gd` 的单测。
##
## 最有价值的一组是**和 road_test 的黄金值对拍**：那两个手调值
## （YY `(-38, 6)`、GZ `(403, 6)`、都是 `scale 0.6`）原本记在 `scenes/road_test.tscn` 里，
## **该场景在正文引擎验收通过后已删除**，取值冻结成下面三个常量。
## 它是唯一已知「看起来是对的」的取景。公式能把它们算回来，就说明公式没跑偏。
##
## 对拍用的是**默认口径**（`DEFAULT_SCALE_MODE = CONTENT_HEIGHT`）。换口径 scale
## 会变 —— 画布高口径**过不了**这条 5px 线，末尾有专门一条用例把这个钉住。

const Framing := preload("res://scripts/story_framing.gd")
const Assets := preload("res://scripts/story_assets.gd")

## 已删除的 road_test.tscn 里 YY / GZ 两个 Sprite2D 的实际取值（冻结常量）
const GOLD_YY_POS := Vector2(-38.0, 6.0)
const GOLD_GZ_POS := Vector2(403.0, 6.0)
const GOLD_SCALE := 0.6

## road_test 的 y 是在 `CONTENT_TOP = 20` 那个口径下量的。2026-10-04 用户要求
## 「立绘整体再下沉一些」，`CONTENT_TOP` 改成了 60 → 期望的 y = 黄金值 + 这个下沉量。
## **x 和 scale 不受影响**（下沉只动垂直），所以那两个仍然直接对拍黄金值。
const SINK_PX := 40.0

const POS_TOL := 5.0    # 计划验收：位置误差 < 5px
const SCALE_TOL := 0.01  # 计划验收：scale 误差 < 0.01


func suite_name() -> String:
	return "story_framing"


func setup() -> void:
	Framing.reset_cache()
	Framing.scale_mode = Framing.DEFAULT_SCALE_MODE
	Framing.fixed_scale = Framing.FIXED_SCALE_DEFAULT


func _near(a: float, b: float, tol: float, what: String) -> void:
	assert_true(absf(a - b) <= tol,
			"%s：实得 %.2f，期望 %.2f ± %.2f（差 %.2f）" % [what, a, b, tol, absf(a - b)])


# ---- 黄金值对拍（这一层的存在理由）----

func test_yy_at_left_slot_reproduces_road_test() -> void:
	var f: Dictionary = Framing.frame("YY", "left")
	_near(f.position.x, GOLD_YY_POS.x, POS_TOL, "YY 左槽 x")
	_near(f.position.y, GOLD_YY_POS.y + SINK_PX, POS_TOL, "YY 左槽 y（黄金值 + 下沉量）")
	_near(f.scale, GOLD_SCALE, SCALE_TOL, "YY scale")


func test_gz_at_right_slot_reproduces_road_test() -> void:
	var f: Dictionary = Framing.frame("GZ", "right")
	_near(f.position.x, GOLD_GZ_POS.x, POS_TOL, "GZ 右槽 x")
	_near(f.position.y, GOLD_GZ_POS.y + SINK_PX, POS_TOL, "GZ 右槽 y（黄金值 + 下沉量）")
	_near(f.scale, GOLD_SCALE, SCALE_TOL, "GZ scale")


func test_road_test_golden_is_actually_the_slot_formula() -> void:
	# 反过来验一次：手调值 + 内容框 → 反推出来的槽位应该就落在 1/3 / 2/3 上。
	# 这一条是「公式不是巧合」的证据。
	var m: Dictionary = Framing.metrics_of("YY")
	var content: Rect2i = m["content"]
	var center_x: float = content.position.x + content.size.x * 0.5
	var implied_slot: float = GOLD_YY_POS.x + center_x * GOLD_SCALE
	_near(implied_slot, Framing.slot_x("left"), 2.0,
			"road_test 的 YY x 反推槽位（应落在左 1/3）")


# ---- 取景的硬约束 ----

func test_content_top_is_pinned_for_everyone() -> void:
	# 取景的规则就是「内容框顶对齐 `CONTENT_TOP`」—— 三个槽、所有人都不例外。
	# 这个常量是垂直方向**唯一**的旋钮（2026-10-04 从 20 调到 60 = 整体下沉 40px）。
	for code: String in Assets.all_codes():
		var m: Dictionary = Framing.metrics_of(code)
		var content: Rect2i = m["content"]
		for slot: String in ["left", "center", "right"]:
			var f: Dictionary = Framing.frame(code, slot)
			_near(f.position.y + content.position.y * f.scale,
					Framing.CONTENT_TOP + Framing.char_y_offset(code), 0.01,
					"%s/%s 内容顶" % [code, slot])


func test_content_center_lands_on_the_slot() -> void:
	# 站位是按**内容框中心**横移的，不是按画布中心 —— 这是走位正确的关键。
	for code: String in Assets.all_codes():
		var m: Dictionary = Framing.metrics_of(code)
		var content: Rect2i = m["content"]
		var f: Dictionary = Framing.frame(code, "right")
		var screen_center: float = f.position.x + (content.position.x + content.size.x * 0.5) * f.scale
		_near(screen_center, Framing.slot_x("right"), 0.01, "%s 内容中心" % code)


func test_expr_swap_does_not_move_the_sprite() -> void:
	# `@expr` 换的是纹理，取景只按**角色码**取数 —— 所以位置纹丝不动。
	# 这条成立的前提是「同角色各版差分的内容框一致」（对齐脚本保证），
	# 而**前提本身必须靠 alpha≥16 的 JSON 才成立**：
	#   实测 GZ 各版差分的内容框顶，JSON 口径是 25~26（漂 1px），
	#   但运行时 `get_used_rect()`（alpha>0）是 0~24（**漂 24px**）——
	#   差分上留着 alpha 2..15 的淡雾，清雾只清了 alpha<2。
	#   若改用运行时取数，换表情会当场跳 24px。
	# 所以这里不验运行时，只验「JSON 是唯一来源」这个前提。
	for code: String in ["GZ", "YY"]:
		var m: Dictionary = Framing.metrics_of(code)
		assert_eq(m["source"], "json",
				"%s 必须走 JSON —— 运行时取数在差分上会漂 24px" % code)
	# 取景是 code+slot 的纯函数，没有版本入参 → 「换表情」这条路径上根本不存在位置变量
	var a: Dictionary = Framing.frame("GZ", "right")
	var b: Dictionary = Framing.frame("GZ", "right")
	assert_eq(a.position, b.position)


func test_all_characters_have_similar_content_height() -> void:
	# `CONTENT_HEIGHT` 口径要保证的是**屏幕上的内容高一致**，不是画布里的原始内容高。
	# 2026-11-01：AI 的画风不同（609x1770，内容高 1766，其他角色 1437~1440），
	# 但按内容高归一后屏幕上仍是同一个高度 —— 所以这里直接核「屏幕内容高」。
	Framing.scale_mode = Framing.ScaleMode.CONTENT_HEIGHT
	var hs: Array[float] = []
	for code: String in Assets.all_codes():
		var m: Dictionary = Framing.metrics_of(code)
		var s: float = Framing.frame(code, "center").scale
		# 归一掉角色级缩放系数（AI 0.85）后，屏幕内容高应该一致
		hs.append(float(m["content"].size.y) * s / Framing.char_scale_mult(code))
	var spread: float = hs.max() - hs.min()
	assert_true(spread <= 20.0,
			"各角色屏幕内容高差 %.0fpx，太大 —— CONTENT_HEIGHT 口径会让人物大小不一" % spread)


# ---- 槽位 ----

func test_slots_are_thirds_of_the_screen() -> void:
	_near(Framing.slot_x("left"), 1280.0 / 3.0, 0.01, "左槽")
	_near(Framing.slot_x("center"), 640.0, 0.01, "中槽")
	_near(Framing.slot_x("right"), 1280.0 * 2.0 / 3.0, 0.01, "右槽")


func test_chinese_slot_names_work() -> void:
	assert_eq(Framing.slot_x("左"), Framing.slot_x("left"))
	assert_eq(Framing.slot_x("中间"), Framing.slot_x("center"))
	assert_eq(Framing.slot_x("右"), Framing.slot_x("right"))


func test_fraction_slots_are_screen_fractions() -> void:
	# 分镜要「左 2/5」这种刻度时用。命名槽只是 1/3、1/2、2/3 三个特例。
	_near(Framing.slot_x("2/5"), 1280.0 * 0.4, 0.01, "左 2/5")
	_near(Framing.slot_x("1/5"), 1280.0 * 0.2, 0.01, "左 1/5")
	_near(Framing.slot_x("40%"), Framing.slot_x("2/5"), 0.01, "百分比和分数等价")


func test_fraction_slot_moves_the_sprite_by_the_same_amount() -> void:
	# 取景公式按 slot_x 走，所以比例站位照样把**内容框中心**对到槽上。
	var m: Dictionary = Framing.metrics_of("GZ")
	var content: Rect2i = m["content"]
	var f: Dictionary = Framing.frame("GZ", "2/5")
	var screen_center: float = f.position.x + (content.position.x + content.size.x * 0.5) * f.scale
	_near(screen_center, Framing.slot_x("2/5"), 0.01, "GZ 内容中心落在 2/5")


func test_entry_side_follows_x_not_slot_name() -> void:
	# ⚠️ 这条是「`@show gz 1/5 enter=slide` 从左边进来」的保证。
	# 按槽名判（`slot != "left"`）会把它判成从右边 —— 和肉眼看到的正好相反。
	assert_eq(Framing.entry_side_for_x(Framing.slot_x("1/5")), "left")
	assert_eq(Framing.entry_side_for_x(Framing.slot_x("2/5")), "left")
	assert_eq(Framing.entry_side_for_x(Framing.slot_x("left")), "left")
	assert_eq(Framing.entry_side_for_x(Framing.slot_x("right")), "right")
	assert_eq(Framing.entry_side_for_x(Framing.slot_x("center")), "right",
			"正中算右半屏（`< 0.5` 才算左）")


# ---- 取数四层 ----

func test_all_eight_characters_come_from_the_json() -> void:
	# 主来源是 JSON。任何一个角色掉到运行时兜底都说明 JSON 生成漏了人。
	for code: String in Assets.all_codes():
		var m: Dictionary = Framing.metrics_of(code)
		assert_eq(m["source"], "json", "%s 应该从 portrait_meta.json 取数" % code)
		assert_gt(m["canvas"].x, 0, "%s 画布宽要是正的" % code)


func test_runtime_fallback_returns_a_canvas_and_a_box() -> void:
	# 第三层：JSON 没有时能不能自己从纹理算出来。直接调那个内部函数验。
	var m: Dictionary = Framing._metrics_from_runtime("GZ")
	assert_true(not m.is_empty(), "GZ 有文件，运行时兜底不该返回空")
	assert_eq(m["source"], "runtime", "应该是完整的运行时取数")
	assert_gt(m["content"].size.x, 0)
	assert_gt(m["content"].size.y, 0)


func test_unknown_character_falls_back_to_whole_canvas_not_a_crash() -> void:
	var m: Dictionary = Framing.metrics_of("ZZ")
	assert_eq(m["source"], "fallback")
	assert_eq(m["content"], Rect2i(Vector2i.ZERO, Framing.FALLBACK_CANVAS),
			"兜底时内容框 = 整块画布（退化成画布中心对齐，观感仍可接受）")
	# 不能崩、不能返回空 —— 演出要在最坏的素材情况下也跑得下去
	var f: Dictionary = Framing.frame("ZZ", "center")
	assert_gt(f.scale, 0.0, "兜底也要给出一个正的 scale")


# ---- 屏外坐标 ----

func test_offstage_right_is_beyond_the_screen() -> void:
	assert_gt(Framing.offstage_x("GZ", "right"), 1280.0,
			"往右推要推出屏幕（centered=false，不用算半宽）")


func test_offstage_left_is_negative() -> void:
	assert_true(Framing.offstage_x("GZ", "left") < 0.0, "往左推要是负的")


# ---- 三种缩放口径（计划里的开放问题 3）----

func test_content_height_mode_makes_everyone_the_same_size() -> void:
	# 实测 8 个角色的**内容高都是 1437~1440**，所以按内容高归一 = 大家都 ≈0.6。
	# 这一档不会让 HB（画布 1616、留白多）显得比别人小。
	Framing.scale_mode = Framing.ScaleMode.CONTENT_HEIGHT
	for code: String in Assets.all_codes():
		var m: Dictionary = Framing.metrics_of(code)
		var mult: float = Framing.char_scale_mult(code)
		var s: float = Framing.frame(code, "center").scale
		# 屏幕上的内容高 = TARGET_CONTENT_H × 角色级缩放系数（AI 是 0.85）
		_near(float(m["content"].size.y) * s, Framing.TARGET_CONTENT_H * mult, 0.01,
				"%s 屏幕内容高" % code)
		# 没有特殊系数的 8 个原角色，scale 仍 ≈0.6
		if is_equal_approx(mult, 1.0):
			_near(s, 0.6, 0.01, "内容高口径的 scale")
	# 而且也和 road_test 的黄金值一致
	_near(Framing.frame("YY", "left").position.x, GOLD_YY_POS.x, POS_TOL, "内容高口径下 YY 左槽 x")


func test_fixed_mode_is_exactly_the_given_scale() -> void:
	Framing.scale_mode = Framing.ScaleMode.FIXED
	Framing.fixed_scale = 0.6
	for code: String in Assets.all_codes():
		var expect: float = 0.6 * Framing.char_scale_mult(code)
		_near(Framing.frame(code, "center").scale, expect, 0.0001, "%s 固定口径" % code)


func test_canvas_height_mode_is_kept_but_is_not_the_default() -> void:
	# `CANVAS_HEIGHT` 不是默认档，而且**它过不了 5px 验收线** —— 这条用例把
	# 「为什么不用它」钉下来，免得以后有人觉得「按画布高不是更自然吗」又改回去。
	Framing.scale_mode = Framing.ScaleMode.CANVAS_HEIGHT

	# 代价一：留白多的角色被缩小（HB 画布 1616 vs XG 1450）
	var hb: float = Framing.frame("HB", "center").scale
	var xg: float = Framing.frame("XG", "center").scale
	assert_true(hb < xg - 0.05,
			"HB(画布 1616) 明显小于 XG(画布 1450)：HB=%.4f XG=%.4f" % [hb, xg])

	# 代价二（致命）：YY 内容框偏右，scale 的偏差被横向放大 → 超出 5px 验收线
	var miss: float = absf(Framing.frame("YY", "left").position.x - GOLD_YY_POS.x)
	assert_true(miss > POS_TOL,
			"画布高口径的 YY 左槽应错过黄金值 %.0fpx，实得 %.1fpx" % [POS_TOL, miss])
