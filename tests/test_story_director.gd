@tool
extends McpTestSuite
## `story_director.gd` 的**静态取值函数**单测。
##
## 只测「纯函数」那一层（`_kv_true` / `_kv_num` / `_arg` / `_bg_wants_fade` /
## `_sfx_wait_seconds`）—— 导演本体挂在 `CanvasLayer` 上、跑起来还要场景和
## autoload，不在单测里实例化。
##
## 为什么值得单测这几个看起来「一眼就对」的函数：它们是**剧本参数的唯一入口**，
## 出错的表现全是**静默走默认值**。比如 `wait=0` 要是被读成 true，
## 剧本里写的「一边说一边抖」会变成「抖完才说」—— 不报错、不警告，
## 只有盯着动画看才觉得「好像哪里不对」。

const Director := preload("res://scripts/story_director.gd")


func suite_name() -> String:
	return "story_director"


func _d(kv: Dictionary) -> Dictionary:
	return {"op": "shake", "args": ["gz"], "kv": kv}


# ---- `wait=` 这种布尔键（`_kv_true`）----

func test_missing_key_uses_the_fallback() -> void:
	# 老剧本一行都不用改：没写 `wait=` 就是老行为（抖完再走下一条）。
	assert_true(Director._kv_true(_d({}), "wait", true))
	assert_true(not Director._kv_true(_d({}), "wait", false))


func test_falsy_spellings_are_all_false() -> void:
	for s: String in ["0", "false", "no", "off", "FALSE", " 0 "]:
		assert_true(not Director._kv_true(_d({"wait": s}), "wait", true),
				"`wait=%s` 该读成假" % s)


func test_truthy_spellings_are_all_true() -> void:
	for s: String in ["1", "true", "yes", "on", "TRUE"]:
		assert_true(Director._kv_true(_d({"wait": s}), "wait", false),
				"`wait=%s` 该读成真" % s)


func test_empty_value_falls_back_not_false() -> void:
	# `wait=` 是漏打了右边，不是「明确要假」。按默认走 —— 对 `wait` 来说默认是
	# 「等」，静默变成「不等」会当场改掉演出节奏，比报错还难查。
	assert_true(Director._kv_true(_d({"wait": ""}), "wait", true))
	assert_true(not Director._kv_true(_d({"wait": "   "}), "wait", false))


# ---- 认法和 `_bg_wants_fade()` 是同一套，别两边长出两套 ----

func test_bg_fade_uses_the_same_spellings() -> void:
	# `@bg road fade=0` 应当硬切。这条和上面 `_kv_true` 的认法必须一致，
	# 否则「同一个词在两个指令里意思不同」。
	assert_true(Director._bg_wants_fade({"args": ["road"], "kv": {"fade": "yes"}}))
	assert_true(not Director._bg_wants_fade({"args": ["road"], "kv": {"fade": "off"}}))
	assert_true(not Director._bg_wants_fade({"args": ["road"], "kv": {}}))
	# 位置参数形式的 `fade`
	assert_true(Director._bg_wants_fade({"args": ["road", "fade"], "kv": {}}))


# ---- `@sfx` 的 `wait=`（`_sfx_wait_seconds`）----

# ⚠️ 这几个用例的意义：`wait=len` 要是被读成 0，表现是**音频还在响，
# 下一句台词就推出来了** —— 不报错、不警告，只有盯着看才发现。
# 和 `@shake` 的 `wait=` 是同一类坑，所以同样钉死。

const AUDIO_LEN := 2.32


func test_sfx_without_wait_does_not_block() -> void:
	assert_eq(Director._sfx_wait_seconds("", AUDIO_LEN), 0.0)
	assert_eq(Director._sfx_wait_seconds("   ", AUDIO_LEN), 0.0, "空值 = 没写")


func test_sfx_wait_len_uses_the_clip_length() -> void:
	assert_eq(Director._sfx_wait_seconds("len", AUDIO_LEN), AUDIO_LEN)
	assert_eq(Director._sfx_wait_seconds("LEN", AUDIO_LEN), AUDIO_LEN, "大小写不敏感")
	assert_eq(Director._sfx_wait_seconds("full", AUDIO_LEN), AUDIO_LEN)


func test_sfx_wait_accepts_an_explicit_number_of_seconds() -> void:
	assert_eq(Director._sfx_wait_seconds("1.5", AUDIO_LEN), 1.5)
	assert_eq(Director._sfx_wait_seconds("0", AUDIO_LEN), 0.0, "写 0 = 明确不等")


func test_sfx_wait_with_a_known_length_of_zero_is_safe() -> void:
	# `load()` 失败时 `get_length()` 可能是 0 —— 不能因此变成负数去 create_timer。
	assert_eq(Director._sfx_wait_seconds("len", 0.0), 0.0)


func test_unknown_sfx_wait_reports_instead_of_silently_not_waiting() -> void:
	# `-1.0` = 认不出来，`_do_sfx` 会 push_warning 并当「不等」处理。
	# **不能返回 0** —— 返回 0 就和「没写」分不开了，警告也就发不出来。
	assert_eq(Director._sfx_wait_seconds("longer", AUDIO_LEN), -1.0)
	assert_eq(Director._sfx_wait_seconds("yes", AUDIO_LEN), -1.0)


# ---- 自动播放等多久（`auto_wait_for`）----
# ⚠️ 这条公式坏的典型表现不是报错，是**手感变味**：短句停太久像卡死、
# 长旁白停太短读不完。所以把「短句有底、长句封顶、越长越久」三件事钉死。

func test_auto_wait_is_at_least_the_base() -> void:
	# 空句（`@click` 停点、或只有标点的短句）也不该 0 秒闪过去。
	assert_eq(Director.auto_wait_for(""), Director.AUTO_BASE_SEC)


func test_auto_wait_grows_with_length() -> void:
	var short_wait: float = Director.auto_wait_for("嗯。")
	var long_wait: float = Director.auto_wait_for("这是一句特别长的独白，长到需要多停一会儿才读得完。")
	assert_true(long_wait > short_wait, "长句必须比短句停得久")
	# 严格按字数线性 —— 免得哪天顺手改公式，长句那头的斜率悄悄变了。
	assert_eq(Director.auto_wait_for("一二三四五六七八九十"),
			Director.AUTO_BASE_SEC + 10.0 * Director.AUTO_PER_CHAR_SEC)


func test_auto_wait_is_capped() -> void:
	# 一场 200 字的旁白按线性算要 17 秒，玩家会以为游戏挂了。
	assert_eq(Director.auto_wait_for("字".repeat(200)), Director.AUTO_MAX_SEC)


# ---- `@zoom` 的锚点数学（`zoom_transform`）----
#
# 锚点算错的表现**不报错**，只是「推近以后画面偏了」。所以把三件事钉死：
# 不推时是原位、倍数乘在基准缩放上、锚点那个像素缩放前后落在同一处。

func test_zoom_factor_one_is_a_no_op() -> void:
	var to: Dictionary = Director.zoom_transform(Vector2(0.5, 0.5), 1.0, Vector2(0.75, 0.25))
	assert_eq(to["scale"], Vector2(0.5, 0.5))
	assert_eq(to["position"], Vector2.ZERO)


func test_zoom_scales_the_base_every_time() -> void:
	# 倍率是「在铺满画布的基准缩放上乘」，不是叠在上一次结果上 ——
	# 后者连写两次 1.15 会变成 1.32，第三次就飞出画面了。
	var to: Dictionary = Director.zoom_transform(Vector2(0.5, 0.5), 2.0, Vector2(0.5, 0.5))
	assert_eq(to["scale"], Vector2(1.0, 1.0))


func test_zoom_keeps_the_anchor_pixel_in_place() -> void:
	# 画面上的点 p = 锚点 × 设计分辨率；缩放后它在父坐标里的落点是
	# p × 倍率 + position —— 必须还是 p。
	var base := Vector2(0.5, 0.5)
	var anchor := Vector2(0.75, 0.25)
	var factor := 2.0
	var to: Dictionary = Director.zoom_transform(base, factor, anchor)
	var p := Vector2(anchor.x * Director.DESIGN_W, anchor.y * Director.DESIGN_H)
	var landed: Vector2 = p * factor + (to["position"] as Vector2)
	assert_eq(landed, p)


# ---- 滚轮 ≠ 点击 ----

# 2026-11-08 用户撞上的 bug：在文件管理器里滚一下滚轮，界面直接退出来。
# 根因是 `InputEventMouseButton` 也覆盖滚轮，`pressed` 一样是 true。
func test_wheel_is_not_a_click() -> void:
	assert_true(Director._is_wheel(MOUSE_BUTTON_WHEEL_UP))
	assert_true(Director._is_wheel(MOUSE_BUTTON_WHEEL_DOWN))
	assert_true(Director._is_wheel(MOUSE_BUTTON_WHEEL_LEFT))
	assert_true(Director._is_wheel(MOUSE_BUTTON_WHEEL_RIGHT))


func test_real_buttons_are_clicks() -> void:
	assert_false(Director._is_wheel(MOUSE_BUTTON_LEFT))
	assert_false(Director._is_wheel(MOUSE_BUTTON_RIGHT))
	assert_false(Director._is_wheel(MOUSE_BUTTON_MIDDLE))


# ---- 设置里的「快进速度」倍率（2026-11-24）----
# 1.0x = 原来的快进；**两句间隔**反比缩放，**演出缩放**封顶 1.0
# （慢速快进只是翻得慢，不该让动画比正常还慢）。

func test_ff_step_scales_inversely_with_speed() -> void:
	assert_eq(Director.ff_step_sec(1.0), Director.FF_STEP_SEC)
	assert_eq(Director.ff_step_sec(2.0), Director.FF_STEP_SEC / 2.0)
	assert_eq(Director.ff_step_sec(0.1), Director.FF_STEP_SEC / 0.1)
	# 除以 0 的护栏（设置里不会给 0，但静态函数要安全）。
	assert_eq(Director.ff_step_sec(0.0), Director.FF_STEP_SEC / 0.01)


func test_ff_time_scale_caps_at_normal_speed() -> void:
	assert_eq(Director.ff_time_scale(1.0), Director.FF_TIME_SCALE)
	assert_eq(Director.ff_time_scale(2.0), Director.FF_TIME_SCALE / 2.0)
	# 0.2 / 0.1 = 2.0 → 封顶 1.0（0.1x 慢速快进的演出按正常速度播）。
	assert_eq(Director.ff_time_scale(0.1), 1.0)
