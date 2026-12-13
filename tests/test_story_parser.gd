@tool
extends McpTestSuite
## `story_parser.gd` 的单测。解析器是纯函数，所以这层不需要场景、不需要游戏在跑。
##
## 重点覆盖「会被写正文的人真踩到」的边界：冒号歧义、CRLF、`@say` 逃逸、
## 未知/预留指令。这些错了不会崩，只会**静默显示错的内容** —— 更难发现。

const Parser := preload("res://scripts/story_parser.gd")

const CAST: Array[String] = ["YY", "GZ", "XG"]


func suite_name() -> String:
	return "story_parser"


## 解析一段文本，返回 directives / errors。省掉每个用例里的重复样板。
func _p(text: String) -> Dictionary:
	return Parser.parse(text, CAST)


func _one(text: String) -> Dictionary:
	var r: Dictionary = _p(text)
	var ds: Array = r.directives
	assert_eq(ds.size(), 1, "应恰好解析出 1 条指令，实得 %d（errors: %s）"
			% [ds.size(), str(r.errors)])
	if ds.is_empty():
		return {}
	return ds[0]


# ---- 行型分类 ----

func test_blank_and_comment_lines_are_skipped() -> void:
	var r: Dictionary = _p("\n   \n# 这一整行是注释\n\t\n")
	assert_eq(r.directives.size(), 0)
	assert_eq(r.errors.size(), 0)


func test_hash_inside_text_is_not_a_comment() -> void:
	# `#` 只在**行首**才是注释；出现在正文里必须原样保留。
	var d: Dictionary = _one("YY: 这是 # 号不是注释")
	assert_eq(d.op, "say")
	assert_eq(d.body, "这是 # 号不是注释")


# ---- 台词 / 旁白 ----

func test_dialogue_line() -> void:
	var d: Dictionary = _one("YY: 你好")
	assert_eq(d.op, "say")
	assert_eq(d.speaker, "YY")
	assert_eq(d.body, "你好")


func test_speaker_code_is_case_insensitive() -> void:
	var d: Dictionary = _one("yy: 你好")
	assert_eq(d.speaker, "YY", "角色码应统一成大写")


func test_only_first_colon_splits() -> void:
	# 正文里的冒号必须留得住 —— 这是「台词里出现冒号」的主要踩法。
	var d: Dictionary = _one("YY: 时间: 12点")
	assert_eq(d.speaker, "YY")
	assert_eq(d.body, "时间: 12点")


func test_fullwidth_colon_works() -> void:
	var d: Dictionary = _one("GZ： 全角冒号")
	assert_eq(d.speaker, "GZ")
	assert_eq(d.body, "全角冒号")


func test_unknown_prefix_makes_whole_line_narration() -> void:
	# ⚠️ 必须是**整行**旁白，不是砍掉冒号左边 —— 否则这句会只剩「别回头」。
	var d: Dictionary = _one("他想起一句话：别回头")
	assert_eq(d.speaker, "", "冒号左边不是角色码 → 旁白")
	assert_eq(d.body, "他想起一句话：别回头")


func test_chinese_narration_is_not_flagged_as_code_typo() -> void:
	var r: Dictionary = _p("他想起一句话：别回头")
	assert_eq(r.errors.size(), 0, "中文旁白不该被当成角色码笔误")


func test_code_typo_is_flagged_but_still_narrated() -> void:
	# `YY` 打成 `YG`：不能崩，但**绝不能静默** —— 否则这一行会变成旁白，
	# 玩家只会觉得「怎么没名字」，写正文的人根本发现不了。
	var r: Dictionary = _p("YG: 你好")
	assert_eq(r.directives.size(), 1, "行要留下（降级成旁白）")
	assert_eq(r.directives[0].speaker, "")
	assert_eq(r.errors.size(), 1, "但要报一条提醒")
	assert_eq(r.errors[0].severity, "warning", "是提醒不是错误：行没被丢掉")


func test_narration_without_colon() -> void:
	var d: Dictionary = _one("天色暗了下来。")
	assert_eq(d.op, "say")
	assert_eq(d.speaker, "")
	assert_eq(d.body, "天色暗了下来。")


func test_only_one_space_after_colon_is_eaten() -> void:
	var d: Dictionary = _one("YY:   两个空格")
	assert_eq(d.body, "  两个空格", "只吃掉冒号后的一个空格")


func test_say_escape_hatch_keeps_spaces_and_colons() -> void:
	# 以 `@` 开头、或含冒号的旁白，靠 `@say` 逃逸。
	var d: Dictionary = _one("@say 他顿住了：这不是巧合")
	assert_eq(d.op, "say")
	assert_eq(d.args.size(), 1)
	assert_eq(d.args[0], "他顿住了：这不是巧合")


func test_title_keeps_spaces_and_dashes_as_text() -> void:
	# `@title` 和 `@say` 一样：正文整段不切参数，空格和破折号都留着。
	var d: Dictionary = _one("@title 以我们的名义—— 第 二 章")
	assert_eq(d.op, "title")
	assert_eq(d.args.size(), 1)
	assert_eq(d.args[0], "以我们的名义—— 第 二 章")


# ---- 指令 ----

func test_positional_and_keyword_args() -> void:
	var d: Dictionary = _one("@show gz right enter=slide dur=0.45")
	assert_eq(d.op, "show")
	assert_eq(d.args, ["gz", "right"])
	assert_eq(d.kv.get("enter"), "slide")
	assert_eq(d.kv.get("dur"), "0.45")


func test_command_name_is_case_insensitive() -> void:
	var d: Dictionary = _one("@BG road")
	assert_eq(d.op, "bg")


func test_empty_command_reports_error() -> void:
	var r: Dictionary = _p("@")
	assert_eq(r.directives.size(), 0)
	assert_eq(r.errors.size(), 1)


func test_unknown_command_reports_error() -> void:
	var r: Dictionary = _p("@teleport yy")
	assert_eq(r.directives.size(), 0)
	assert_eq(r.errors.size(), 1)
	assert_contains(r.errors[0].msg, "未知指令")
	assert_eq(r.errors[0].severity, "error", "行被丢掉了 → 是 error 不是 warning")


func test_reserved_command_reports_unsupported_not_unknown() -> void:
	# 预留指令要能和「错别字」区分开，否则剧本里先写着会被当成 bug。
	var r: Dictionary = _p("@jump chapter02")
	assert_eq(r.directives.size(), 0)
	assert_eq(r.errors.size(), 1)
	assert_contains(r.errors[0].msg, "预留")


func test_new_演出_ops_are_known() -> void:
	# 不加进 KNOWN_OPS 的话这三条会被当「未知指令」**整行丢掉** —— 演出静默少一拍。
	for src: String in ["@nudge gz dy=-40", "@hidebox", "@showbox"]:
		var r: Dictionary = _p(src)
		assert_eq(r.errors.size(), 0, "`%s` 不该报错：%s" % [src, str(r.errors)])
		assert_eq(r.directives.size(), 1, "`%s` 该留下一条指令" % src)


func test_size_op_is_known() -> void:
	# 不加进 KNOWN_OPS 的话 `@size 40` 会被当未知指令**整行丢掉** ——
	# 于是那句「别去！！！」不会变大，而且只在正式剧本里才看得出来。
	var d: Dictionary = _one("@size 40")
	assert_eq(d.op, "size")
	assert_eq(d.args, ["40"])


func test_cg_op_is_known() -> void:
	# 不加进 KNOWN_OPS 的话 `@cg WXG-1-ol` 会被当未知指令**整行丢掉** —— CG 不出来，
	# 而且不报错，只在正式剧本里看得到。
	var d: Dictionary = _one("@cg WXG-1-ol fade dur=1.0")
	assert_eq(d.op, "cg")
	assert_eq(d.args, ["WXG-1-ol", "fade"], "`fade` 是位置参数（和 `@bg` 一样）")
	assert_eq(d.kv.get("dur"), "1.0")


func test_name_op_and_new_show_move_keywords_are_known() -> void:
	# `@name` 曾经是「预留指令」，2026-11-03 为了「章节中途才揭晓真名」实现。
	var n: Dictionary = _one("@name ll 铃兰 罗德岛")
	assert_eq(n.args, ["ll", "铃兰", "罗德岛"], "显示名和所属都是位置参数")

	var s: Dictionary = _one("@show ai 1/2 0.8 enter=slide from=right ease=inout")
	assert_eq(s.kv.get("from"), "right", "from= 该落进 kv，落到 args 里会静默失效")
	assert_eq(s.kv.get("ease"), "inout", "ease= 同上")
	assert_eq(s.args, ["ai", "1/2", "0.8"])

	var m: Dictionary = _one("@move ll 1/4 wait=0")
	assert_eq(m.kv.get("wait"), "0", "wait=0 该落进 kv（否则两个人不同时动）")

	# 2026-11-03 加：`@show … wait=0` = 不等入场动画走完（两个人**同时**淡进来）。
	var sh: Dictionary = _one("@show ll 1/5 0.8 enter=fade wait=0")
	assert_eq(sh.kv.get("wait"), "0", "wait=0 该落进 kv（否则会一前一后淡入）")
	assert_eq(sh.args, ["ll", "1/5", "0.8"])


func test_shake_axis_is_a_keyword_arg() -> void:
	var d: Dictionary = _one("@shake gz axis=x strength=0.8")
	assert_eq(d.args, ["gz"], "axis= 是键值对，不该落到位置参数里")
	assert_eq(d.kv.get("axis"), "x")


func test_shake_cycles_and_decay_are_keyword_args() -> void:
	# 这一行是 `story/chapter01.txt` 里鸽子入场抖动的**原文**。
	# ⚠️ `kv` 里存的是**字符串**（导演自己 `_kv_num` 转）—— 这里就按字符串对，
	# 免得以后有人把解析层改成存数字、单测跟着一起漂。
	var d: Dictionary = _one("@shake gz axis=x strength=0.8 dur=0.52 cycles=3 decay=0.72")
	assert_eq(d.args, ["gz"], "四个键值对都不该落到位置参数里")
	assert_eq(d.kv.get("cycles"), "3")
	assert_eq(d.kv.get("decay"), "0.72")
	assert_eq(d.kv.get("axis"), "x")


func test_bg_none_is_parsed_like_any_background_name() -> void:
	# `none` 是**素材名位置上的一个特例词**，解析层一视同仁（它不查素材，
	# 「特例」那层判断在 `story_assets.is_no_background`）。所以这里只钉住：
	# 三个 token 各就各位，别让 `fade` 落到 args 里。
	var d: Dictionary = _one("@bg none fade dur=1.0")
	assert_eq(d.op, "bg")
	assert_eq(d.args, ["none", "fade"], "`fade` 是位置参数（`_bg_wants_fade` 扫 args[1..]）")
	assert_eq(d.kv.get("dur"), "1.0")


func test_sfx_wait_is_a_keyword_arg() -> void:
	# 站台广播那行的原文。`wait=len` 必须落进 kv —— 落到 args 里的话
	# 导演读不到，会**静默退化成「不等」**（音频还在响就把下一句推出来）。
	var d: Dictionary = _one("@sfx railway_station wait=len")
	assert_eq(d.args, ["railway_station"], "wait= 不该落到位置参数里")
	assert_eq(d.kv.get("wait"), "len")


func test_hidebox_dur_is_a_keyword_arg() -> void:
	# 结局「背景和文本框一起淡出」那行。`dur=` 落到 args 里的话导演读不到，
	# 会**静默退化成硬收**（框瞬间消失，和背景不同步）。
	var d: Dictionary = _one("@hidebox dur=0.6")
	assert_eq(d.op, "hidebox")
	assert_eq(d.args, [], "dur= 不该落到位置参数里")
	assert_eq(d.kv.get("dur"), "0.6")


func test_title_off_with_dur_keeps_it_in_the_body() -> void:
	# `@title` 的正文是**整行剩下的全部内容**（`@say` 同待遇）——
	# `off dur=0.4` 都留在 args[0]，由导演自己解析（它还要认 `flash …` 的那些键）。
	var d: Dictionary = _one("@title off dur=0.4")
	assert_eq(d.op, "title")
	assert_eq(d.args, ["off dur=0.4"])
	assert_eq(d.kv.size(), 0, "`@title` 不切键值对")


func test_end_fadein_is_a_keyword_arg() -> void:
	# 结尾从黑屏进 3D 关那行的原文。`fadein=` 落到位置参数里的话导演读不到，
	# 会**静默退化成老行为**（黑场淡出 0.6 + 淡入 0.6，还多黑半秒多）。
	var d: Dictionary = _one("@end res://scenes/test_3d.tscn fadein=1")
	assert_eq(d.op, "end")
	assert_eq(d.args, ["res://scenes/test_3d.tscn"], "场景路径是位置参数")
	assert_eq(d.kv.get("fadein"), "1", "fadein= 该落进 kv，落到 args 里会静默失效")


func test_shake_wait_is_a_keyword_arg() -> void:
	# 「一边说一边抖」那行的原文。`wait=0` 落进 kv 才会被导演看见 ——
	# 落到 args 里的话 `_kv_true` 读不到，会**静默退化成老行为**（抖完才说）。
	var d: Dictionary = _one("@shake gz axis=x strength=0.8 dur=0.52 cycles=3 decay=0.72 wait=0")
	assert_eq(d.args, ["gz"], "wait= 不该落到位置参数里")
	assert_eq(d.kv.get("wait"), "0")


# ---- 真实文本的分块 ----

func test_crlf_does_not_leak_into_body() -> void:
	# ⚠️ Windows 下 .txt 常是 CRLF；不处理的话正文会拖尾 `\r`，Label 排版出怪相。
	var r: Dictionary = _p("YY: 你好\r\nGZ: 我也好\r\n")
	assert_eq(r.directives.size(), 2)
	assert_eq(r.directives[0].body, "你好")
	assert_eq(r.directives[1].body, "我也好")


func test_line_numbers_point_at_the_real_line() -> void:
	var r: Dictionary = _p("# 注释\n\nYY: 第一句\n@bogus\nGZ: 第二句\n")
	assert_eq(r.directives.size(), 2)
	assert_eq(r.directives[0].line, 3)
	assert_eq(r.directives[1].line, 5)
	assert_eq(r.errors[0].line, 4)


func test_a_whole_chapter_parses_without_errors() -> void:
	var src: String = "\n".join([
		"# chapter01",
		"@bg road",
		"@show yy left enter=fade dur=0.7",
		"@wait 0.45",
		"YY: 请输入文本~",
		"@show gz right enter=slide dur=0.45",
		"@click",
		"@shake gz",
		"@expr gz shock",
		"GZ: ！？强强？！",
		"@end",
	])
	var r: Dictionary = _p(src)
	assert_eq(r.errors.size(), 0, "不该有错误：%s" % str(r.errors))
	# 11 行里第一行是注释 → 10 条指令
	assert_eq(r.directives.size(), 10)
