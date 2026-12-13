@tool
extends McpTestSuite
## `story_assets.gd` 的单测：素材名解析 + 加载期校验。
##
## 这些用例的价值在于**抓住「静默错位」**：素材名写错不会崩，只会
## 「立绘不出来」「表情没变」「背景还是上一张」—— 比崩溃难查得多。

const Assets := preload("res://scripts/story_assets.gd")
const Parser := preload("res://scripts/story_parser.gd")

const CHAPTER01 := "res://story/chapter01.txt"
const ENDING := "res://story/ending.txt"


func suite_name() -> String:
	return "story_assets"


func setup() -> void:
	Assets.reset_index()


# ---- 立绘索引 ----

func test_all_portrait_codes_are_indexed() -> void:
	# 2026-11-01 加入 AI（艾茵）—— aligned/AI0.1-rm.png；
	# 同晚加入 LL（铃兰）—— aligned/LL0.1-rm.png；
	# 2026-11-04 加入 SF（索芙）—— aligned/SF0.1-rm.png（+ 23 张差分）。
	assert_eq(Assets.all_codes(), ["AI", "EY", "FD", "GZ", "HB", "JG", "LL", "NG", "SF", "XG", "YY"])


func test_base_portrait_resolves() -> void:
	var p: String = Assets.portrait_path("gz", "0.1")
	assert_contains(p, "aligned/GZ0.1-rm.png", "基准立绘在 aligned/ 根，不是 difference/")


func test_difference_portrait_resolves() -> void:
	var p: String = Assets.portrait_path("GZ", "1.0")
	assert_contains(p, "aligned/difference/GZ1.0-rm.png")


func test_the_one_file_missing_the_rm_suffix_still_resolves() -> void:
	# ⚠️ `aligned/difference/YY0.8.png` 是全库唯一漏了 `-rm` 的文件。
	# 扫描时记真实文件名就是为了这个 —— 不该有任何特判分支，但必须能找到。
	var p: String = Assets.portrait_path("YY", "0.8")
	assert_ne(p, "", "YY 0.8 必须能解析出来")
	assert_contains(p, "YY0.8")


func test_missing_version_returns_empty_not_a_guess() -> void:
	assert_eq(Assets.portrait_path("GZ", "9.9"), "", "不存在的版本要返回空，不能瞎猜一个")


func test_portrait_versions_are_sorted_numerically() -> void:
	# 字符串排序会把 "1.0" 排到 "0.9" 前面 —— 报错里的「可用版本」会很难看。
	var vs: Array = Assets.portrait_versions("GZ")
	assert_gt(vs.size(), 10)
	assert_eq(vs[0], "0.1")
	# 2026-11-12：GZ 多了 1.6 差分（`@show gz … 1.6` 在正文里用过），最大值跟着往后挪。
	assert_eq(vs[vs.size() - 1], "1.6")


# ---- 背景索引 ----

func test_background_family_name_resolves() -> void:
	var p: String = Assets.background_path("dormitory")
	assert_contains(p, "scene/game/dormitory-1-0.1.png")


func test_background_numbered_name_resolves() -> void:
	var p: String = Assets.background_path("dormitory-1")
	assert_contains(p, "dormitory-1-0.1.png")


func test_ambiguous_family_is_deterministic() -> void:
	# `bedroom` 有 4 张。多义时必须**确定性地**取编号最小的，
	# 否则每次跑游戏背景都可能不一样。
	var p: String = Assets.background_path("bedroom")
	assert_contains(p, "bedroom-1-0.1.png")


func test_background_lookup_is_case_insensitive() -> void:
	assert_eq(Assets.background_path("DORMITORY"), Assets.background_path("dormitory"))


func test_missing_background_returns_empty() -> void:
	assert_eq(Assets.background_path("roadd"), "")


# ---- `@bg none`（回到全黑）----

func test_no_background_token_is_recognized() -> void:
	# `@bg none` 不是素材名，是特例 —— 撤掉背景 + 立绘退场 + 切回开场那套版面。
	for t: String in ["none", "off", "无", "黑屏", "全黑", "没有", " NONE ", "None"]:
		assert_true(Assets.is_no_background(t), "`%s` 该被认成「回到全黑」" % t)
	assert_false(Assets.is_no_background("road"))
	assert_false(Assets.is_no_background(""))
	# ⚠️ 故意不收 `black` —— 那是个很自然会出现的背景族名（black-1-0.1.png），
	# 收进来就会和真素材打架。
	assert_false(Assets.is_no_background("black"))


func test_bg_none_validates_cleanly() -> void:
	# ⚠️ 这条是这次改动的**回归网**：特例名不走查文件，所以 `@bg none` 不能被报
	# 「背景不存在」—— 报错的话剧本作者会去建一个叫 none 的图，然后发现没用。
	var cast: Dictionary = Assets.load_cast()
	for src: String in ["@bg none\n", "@bg none fade dur=1.0\n", "@bg 黑屏 fade\n"]:
		var problems: Array = Assets.validate(Parser.parse(src, cast.keys()).directives, cast, {})
		assert_eq(problems.size(), 0, "`%s` 该通过校验：%s"
				% [src.strip_edges(), Assets.format_report(problems, "<t>")])


func test_background_typo_still_reports_and_mentions_none() -> void:
	# 反过来：真写错背景名时，报错里的「可写的有：…」得把 `none` 也提一句，
	# 否则没人知道还有这个特例。
	var cast: Dictionary = Assets.load_cast()
	var problems: Array = Assets.validate(Parser.parse("@bg roadd\n", cast.keys()).directives, cast, {})
	assert_eq(problems.size(), 1)
	assert_contains(problems[0].msg, "none")


# ---- 事件 CG（`@cg`）----

func test_cg_resolves_from_its_own_folder() -> void:
	# CG 在 `cg/game/`，**不在** `scene/game/` —— 两个索引是分开扫的，
	# 拿 `@bg` 是找不到 CG 的（反过来也一样）。
	var p: String = Assets.cg_path("WXG-1-ol")
	assert_contains(p, "cg/game/WXG-1-ol.png")
	assert_eq(Assets.background_path("WXG-1-ol"), "", "CG 不该出现在背景索引里")


func test_cg_lookup_is_case_insensitive() -> void:
	assert_eq(Assets.cg_path("wxg-1-ol"), Assets.cg_path("WXG-1-ol"))


func test_missing_cg_returns_empty() -> void:
	assert_eq(Assets.cg_path("nope"), "")


func test_cg_none_is_the_dismiss_token() -> void:
	# `@cg none` = 收起 CG。词表和 `@bg none` 共用。
	assert_true(Assets.is_no_cg("none"))
	assert_true(Assets.is_no_cg(" 无 "))
	assert_false(Assets.is_no_cg("WXG-1-ol"))


func test_cg_validates_clean_and_reports_typos() -> void:
	var cast: Dictionary = Assets.load_cast()
	for src: String in ["@cg WXG-1-ol\n", "@cg WXG-1-ol fade dur=1.0\n", "@cg none\n"]:
		var problems: Array = Assets.validate(Parser.parse(src, cast.keys()).directives, cast, {})
		assert_eq(problems.size(), 0, "`%s` 该通过校验：%s"
				% [src.strip_edges(), Assets.format_report(problems, "<t>")])
	# 写错名字要报出来，并且顺带告诉人「还能写 none」。
	var bad: Array = Assets.validate(
			Parser.parse("@cg WXG-2-ol\n", cast.keys()).directives, cast, {})
	assert_eq(bad.size(), 1)
	assert_contains(bad[0].msg, "none")


# ---- 音效 ----

func test_sfx_resolves() -> void:
	assert_contains(Assets.sfx_path("type_tick"), "sfx/type_tick.wav")


func test_audio_dir_and_mp3_are_found_by_the_same_lookup() -> void:
	# ⚠️ 用户把 `railway_station.mp3` 丢在 `BackgroundResource/audio/` 里。
	# 剧本里**不该**出现目录名和扩展名 —— 找不到就是「音频不存在，跳过」，
	# 演出静默少一段声音，所以这里必须钉住。
	var p: String = Assets.sfx_path("railway_station")
	assert_ne(p, "", "audio/ 下的 mp3 必须能被 @sfx 找到")
	assert_contains(p, "audio/railway_station.mp3")


func test_missing_sfx_returns_empty() -> void:
	assert_eq(Assets.sfx_path("no_such_sound"), "")


func test_audio_dir_is_listed_in_the_error_message() -> void:
	# `@sfx` 名字写错时的「可写的有：…」必须把 `audio/` 里的也列出来 ——
	# 只列 `sfx/` 的话，用户会以为自己的 mp3 根本没被看见。
	var cast: Dictionary = Assets.load_cast()
	var problems: Array = Assets.validate(
			Parser.parse("@sfx no_such_sound\n", cast.keys()).directives, cast, {})
	assert_eq(problems.size(), 1)
	assert_contains(problems[0].msg, "railway_station")


# ---- 角色表 / 表达式别名 ----

func test_cast_loads_display_name_and_affiliation() -> void:
	# ⚠️ 这几个值是 story/cast.txt 里的**正文内容**，不是代码常量 ——
	# 改角色显示名时这里要跟着改（改完立刻生效的正是这个文件）。
	var cast: Dictionary = Assets.load_cast()
	# 2026-11-10：cast 现有 19 条 —— 11 个能上台的（含 AI、LL、SF）
	# + VM / LRA / GB / XZA / YYU / XSM / SYS 只登记（没有立绘，只出声）
	# + GZ&EY 组合说话人（`&` 连接，聚焦时两边都保持常亮，见 cast.txt 注释）。
	# XSM 和 VM 是**同一个实体**（那台饮料机）的两段显示名，见 cast.txt 注释。
	assert_eq(cast.size(), 19, "11 个能上台的 + 7 个只登记 + 1 个组合")
	assert_eq(cast["GZ"].name, "鸽子")
	assert_eq(cast["GZ"].affil, "Sias")
	# 2026-11-04：EY 揭晓成「二严 | AWCTC」了，改用还没定所属的 FD 验空串。
	assert_eq(cast["FD"].affil, "", "没写所属的角色，所属是空串而不是报错")
	# 名字揭晓后的那一段：显示名 + 所属都要对得上 cast.txt。
	assert_eq(cast["XSM"].name, "十字神明")
	assert_eq(cast["XSM"].affil, "旧日之神")


func test_cast_member_without_a_portrait_can_speak_but_not_enter() -> void:
	# 路人A 只出声、不上台。台词行走的是 `say`，而 `validate()` 只查 `@` 指令 ——
	# 所以「在角色表里、没有立绘」**说话不报错**，这正是要的能力。
	var cast: Dictionary = Assets.load_cast()
	assert_eq(cast["LRA"].name, "路人A")
	assert_eq(cast["LRA"].affil, "", "整条竖线没写 → 所属是空串")
	assert_eq(cast["GB"].name, "广播", "站台广播同理：只出声，不显所属")
	assert_eq(cast["GB"].affil, "")

	var parsed: Dictionary = Parser.parse("LRA: 小伙子，这里好像是我的座位吧...\n", cast.keys())
	assert_eq(parsed.errors.size(), 0, "角色表里的码说话不该被当成旁白")
	assert_eq(parsed.directives[0].speaker, "LRA", "而且不会被降级成旁白")
	assert_eq(Assets.validate(parsed.directives, cast, {}).size(), 0,
			"台词行不查立绘，没有立绘也能说话")

	# 反过来才是错的：拿没立绘的人写演出指令 → 校验**必须**报出来，
	# 否则剧本会在台上静默少一个人（或者演出时才 warning）。
	var bad: Array = Assets.validate(Parser.parse("@dim LRA 0.5\n", cast.keys()).directives, cast, {})
	assert_eq(bad.size(), 1, "没立绘的人不能上演出指令")
	assert_contains(bad[0].msg, "没有立绘")


func test_expression_alias_maps_to_version() -> void:
	var e: Dictionary = Assets.load_expressions()
	assert_eq(Assets.expression_version("GZ", "shock", e), "1.0")


func test_builtin_normal_aliases_need_no_config() -> void:
	var e: Dictionary = Assets.load_expressions()
	assert_eq(Assets.expression_version("GZ", "normal", e), "0.1")
	assert_eq(Assets.expression_version("GZ", "base", e), "0.1")
	assert_eq(Assets.expression_version("GZ", "", e), "0.1", "不写版本 = 基准立绘")


func test_unknown_alias_returns_empty() -> void:
	var e: Dictionary = Assets.load_expressions()
	assert_eq(Assets.expression_version("GZ", "sneeze", e), "")


func test_slot_accepts_chinese_and_english() -> void:
	assert_eq(Assets.slot_of("left"), "left")
	assert_eq(Assets.slot_of("左"), "left")
	assert_eq(Assets.slot_of("中间"), "center")
	assert_eq(Assets.slot_of("右"), "right")
	assert_eq(Assets.slot_of("左上"), "", "认不出来要返回空，让调用方报错")


# ---- 位置比例 ----

func test_position_fraction_accepts_fraction_and_percent() -> void:
	assert_eq(Assets.position_fraction("2/5"), 0.4)
	assert_eq(Assets.position_fraction("1/5"), 0.2)
	assert_eq(Assets.position_fraction("40%"), 0.4)
	assert_eq(Assets.position_fraction(" 2/5 "), 0.4, "两边空格要吃掉")
	assert_eq(Assets.position_fraction("0%"), 0.0)
	assert_eq(Assets.position_fraction("100%"), 1.0)


func test_position_fraction_rejects_junk() -> void:
	assert_eq(Assets.position_fraction("left"), -1.0, "命名槽不走这条路")
	assert_eq(Assets.position_fraction(""), -1.0)
	assert_eq(Assets.position_fraction("2/0"), -1.0, "分母为 0 要拒绝，不能崩")
	assert_eq(Assets.position_fraction("3/2"), -1.0, "越界要拒绝，**不许偷偷 clamp 到最右边**")
	assert_eq(Assets.position_fraction("-1/2"), -1.0)
	assert_eq(Assets.position_fraction("a/b"), -1.0)
	assert_eq(Assets.position_fraction("/5"), -1.0)
	assert_eq(Assets.position_fraction("2/"), -1.0)
	assert_eq(Assets.position_fraction("%"), -1.0)


func test_bare_decimal_is_not_a_position() -> void:
	# ⚠️ 这是**故意的**：`0.4` 在 `@show gz 0.4` 里已经是「版本号 0.4」。
	# 让它兼作比例就有了二义性 —— 想要精确位置得写 `2/5` 或 `40%`。
	assert_eq(Assets.position_fraction("0.4"), -1.0)


func test_is_position_covers_both_spellings() -> void:
	assert_true(Assets.is_position("left"))
	assert_true(Assets.is_position("左"))
	assert_true(Assets.is_position("2/5"))
	assert_true(Assets.is_position("40%"))
	assert_false(Assets.is_position("0.4"), "裸小数是版本号，不是位置")
	assert_false(Assets.is_position("左上"))
	assert_false(Assets.is_position("3/2"), "越界的不算位置")


# ---- 校验 ----

func test_chapter01_validates_clean() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse_file(CHAPTER01, cast.keys())
	assert_eq(parsed.errors.size(), 0, "chapter01 解析不该有问题：%s" % str(parsed.errors))
	var problems: Array = Assets.validate(parsed.directives, cast, Assets.load_expressions())
	assert_eq(problems.size(), 0, "chapter01 校验不该有问题：%s" % Assets.format_report(problems, CHAPTER01))


func test_ending_validates_clean() -> void:
	# 结局是一份独立剧本（3D 关抵达目标后由 `request_chapter()` 切进来）。
	# 它也会漂 —— 背景名、角色码、`@` 写法写错都只静默失效，所以跟着一起校验。
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse_file(ENDING, cast.keys())
	assert_eq(parsed.errors.size(), 0, "ending 解析不该有问题：%s" % str(parsed.errors))
	var problems: Array = Assets.validate(parsed.directives, cast, Assets.load_expressions())
	assert_eq(problems.size(), 0, "ending 校验不该有问题：%s" % Assets.format_report(problems, ENDING))


func test_typo_in_background_name_is_reported_with_line_number() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("# 注释\n@bg roadd\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 1, "拼错的背景必须报出来")
	assert_eq(problems[0].line, 2)
	assert_eq(problems[0].severity, "error")
	assert_contains(problems[0].msg, "不存在")


func test_missing_expression_is_reported() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("@show gz 9.9\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 1)
	assert_contains(problems[0].msg, "9.9")


func test_character_without_portrait_is_reported() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("@focus ZZ\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 1)
	assert_contains(problems[0].msg, "立绘")


func test_show_with_a_speaker_not_in_cast_warns_but_passes() -> void:
	# 有立绘、没进角色表 → 上得了场但说不了话。是提醒，不是错误。
	var parsed: Dictionary = Parser.parse("@show ey\n", [])
	var problems: Array = Assets.validate(parsed.directives, {}, {})
	assert_eq(problems.size(), 1)
	assert_eq(problems[0].severity, "warning")


func test_move_accepts_a_fraction_position() -> void:
	# 不认比例的话，新剧本的 `@move gz 2/5` 会被误报成「站位不认识」。
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("@move gz 2/5\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 0, "比例站位该通过：%s" % Assets.format_report(problems, "<t>"))


func test_show_accepts_a_fraction_position() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("@show gz 1/5 0.9 enter=slide\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 0, "比例站位该通过：%s" % Assets.format_report(problems, "<t>"))


func test_move_rejects_an_out_of_range_fraction() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("@move gz 3/2\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 1)
	assert_eq(problems[0].severity, "error")
	assert_contains(problems[0].msg, "站位")


func test_move_rejects_a_zero_denominator() -> void:
	var cast: Dictionary = Assets.load_cast()
	var parsed: Dictionary = Parser.parse("@move gz 2/0\n", cast.keys())
	var problems: Array = Assets.validate(parsed.directives, cast, {})
	assert_eq(problems.size(), 1)
	assert_eq(problems[0].severity, "error")


func test_size_accepts_a_number_or_reset() -> void:
	var cast: Dictionary = Assets.load_cast()
	for src: String in ["@size 40\n", "@size reset\n"]:
		var problems: Array = Assets.validate(Parser.parse(src, cast.keys()).directives, cast, {})
		assert_eq(problems.size(), 0, "`%s` 该通过校验：%s"
				% [src.strip_edges(), Assets.format_report(problems, "<t>")])
	var bad: Array = Assets.validate(Parser.parse("@size 大\n", cast.keys()).directives, cast, {})
	assert_eq(bad.size(), 1, "不是数字也不是 reset 的要报出来")
	assert_eq(bad[0].severity, "error")


func test_name_checks_the_cast_code() -> void:
	var cast: Dictionary = Assets.load_cast()
	var ok: Array = Assets.validate(
			Parser.parse("@name ll 铃兰 罗德岛\n", cast.keys()).directives, cast, {})
	assert_eq(ok.size(), 0, "`@name ll …` 该通过：%s" % Assets.format_report(ok, "<t>"))
	var bad: Array = Assets.validate(Parser.parse("@name zz 铃兰\n", cast.keys()).directives, cast, {})
	assert_eq(bad.size(), 1, "角色码不在角色表里必须报")
	assert_contains(bad[0].msg, "角色表")


func test_nudge_checks_the_character_code() -> void:
	var cast: Dictionary = Assets.load_cast()
	assert_eq(Assets.validate(Parser.parse("@nudge gz dy=-40\n", cast.keys()).directives, cast, {}).size(), 0)
	var bad: Array = Assets.validate(Parser.parse("@nudge ZZ dy=-40\n", cast.keys()).directives, cast, {})
	assert_eq(bad.size(), 1, "nudge 也要查角色码，别让它静默失效")
