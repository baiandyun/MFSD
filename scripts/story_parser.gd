extends RefCounted
## 剧本解析器：**纯文本 → 指令数组**。
##
## 它是**纯函数**：不加载任何资源、不碰场景，喂一个 `String` 就能测
## （见 `tests/test_story_parser.gd`）。素材是否存在是 `story_assets.gd` 的事，
## 这里只管「这行文本是什么意思」。
##
## 【行型】只看行首：
##   * 空行 / `#` 注释（**仅整行**，不做行尾注释 —— 免得吃掉台词里的 `#`）→ 跳过
##   * `@指令 参数...`                                                    → 指令
##   * 其它                                                                → 台词/旁白
##
## 【台词/旁白怎么分】说话人 = **第一个冒号之前**的文本（`:` 和 `：` 都认）。
## 必须在角色表里命中才当对白，否则**整行当旁白**。
##   * `YY: 时间: 12点`   → 说话人 YY，正文「时间: 12点」（只切第一个冒号）
##   * `他想起一句话：别回头` → 左边不是角色 → **整行**当旁白
## ⚠️ 注意是「整行」当旁白，不是砍掉冒号左边 —— 否则上面那句会只剩「别回头」。
## 台词以 `@` 开头又想当旁白 → 用 `@say` 逃逸。
##
## 【为什么不用 class_name】和工程其它脚本一致：用 `preload` 当类型容器，
## 不去动全局类表（那边有「残留 class_name 毒化全局类表」的坑）。

## 本期实现的指令。加新指令**必须同时**加到这里，否则会被报「未知指令」。
const KNOWN_OPS: Array[String] = [
	"bg", "cg", "show", "hide", "expr", "move", "focus", "dim", "shake", "nudge",
	"clear", "wait", "click", "say", "speed", "size", "name", "sfx", "end",
	"hidebox", "showbox", "zoom", "term", "morse", "files", "title",
]

## 预留但**本期不实现**的指令：报「未支持」而不是「未知指令」，
## 这样剧本里先写着也不至于被当成错别字。避免半成品分支。
const RESERVED_OPS: Array[String] = [
	"label", "jump", "if", "bgm", "affil", "load",
]


## 解析一整篇剧本。
##
## `cast_codes` 是角色表的**角色码**列表（大小写不敏感）。
## 返回 `{directives: Array[Dictionary], errors: Array[Dictionary]}`：
##   * `say`  : `{op:"say", speaker:"YY", body:"…", line:int, raw:String}`
##     （旁白的 `speaker` 是空串）
##   * 其余   : `{op:"bg", args:["road"], kv:{"fade":"1"}, line:int, raw:String}`
##   * `errors`: `{line:int, severity:"error"|"warning", msg:String, raw:String}`
##     `severity == "error"` 的那一行**被丢掉了**；`"warning"` 只是提醒，行还在。
static func parse(text: String, cast_codes: Array, _source: String = "<script>") -> Dictionary:
	var directives: Array[Dictionary] = []
	var errors: Array[Dictionary] = []

	var cast: Dictionary = {}
	for c in cast_codes:
		cast[str(c).strip_edges().to_upper()] = true

	# ⚠️ 统一把 CRLF / CR 折成 LF。Windows 下 `.txt` 若带 `\r`，
	# 正文会拖尾一个 `\r`，Label 排版会出怪相。
	var lines: PackedStringArray = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")

	for i in range(lines.size()):
		var lineno: int = i + 1
		var raw: String = lines[i].strip_edges()
		if raw.is_empty() or raw.begins_with("#"):
			continue
		if raw.begins_with("@"):
			var d: Dictionary = _parse_command(raw, lineno, errors)
			if not d.is_empty():
				directives.append(d)
		else:
			directives.append(_parse_say(raw, lineno, cast, errors))

	return {"directives": directives, "errors": errors}


## 从磁盘读一个剧本文件再解析。文件不存在 / 打不开也走 `errors`，不崩。
static func parse_file(path: String, cast_codes: Array) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {
			"directives": [],
			"errors": [_err(0, "剧本文件不存在：" + path, "")],
		}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {
			"directives": [],
			"errors": [_err(0, "剧本文件打不开：" + path, "")],
		}
	var text: String = f.get_as_text()
	f.close()
	return parse(text, cast_codes, path)


# ---- 指令行 ----

static func _parse_command(line: String, lineno: int, errors: Array) -> Dictionary:
	var body: String = line.substr(1)              # 去掉行首的 `@`
	var sp: int = body.find(" ")
	var op: String = (body if sp < 0 else body.substr(0, sp)).strip_edges().to_lower()
	var rest: String = "" if sp < 0 else body.substr(sp + 1).strip_edges()

	if op.is_empty():
		errors.append(_err(lineno, "空的指令：只有一个 `@`", line))
		return {}

	if not KNOWN_OPS.has(op):
		if RESERVED_OPS.has(op):
			errors.append(_err(lineno, "`@%s` 是预留指令，本期还没实现" % op, line))
		else:
			errors.append(_err(lineno, "未知指令 `@%s`" % op, line))
		return {}

	# `@say` / `@title` 的正文就是这一行剩下的**全部**内容（可含空格和冒号），
	# 不当参数切 —— `@title 以我们的名义——` 里的空格和破折号都是正文。
	if op == "say" or op == "title":
		return {"op": op, "args": [rest], "kv": {}, "line": lineno, "raw": line}

	var tokens: PackedStringArray = rest.split(" ", false)
	var args: Array = []
	var kv: Dictionary = {}
	for t in tokens:
		var eq: int = t.find("=")
		# 含 `=` 且不是以 `=` 开头 → 键值对；其余一律当位置参数。
		if eq > 0:
			kv[t.substr(0, eq).to_lower()] = t.substr(eq + 1)
		else:
			args.append(t)

	return {"op": op, "args": args, "kv": kv, "line": lineno, "raw": line}


# ---- 台词 / 旁白行 ----

static func _parse_say(line: String, lineno: int, cast: Dictionary, errors: Array) -> Dictionary:
	var narration: Dictionary = {"op": "say", "speaker": "", "body": line, "line": lineno, "raw": line}

	var colon: int = _first_colon(line)
	if colon < 0:
		# 没有冒号 → 整行旁白
		return narration

	var cand: String = line.substr(0, colon).strip_edges().to_upper()
	if not cast.has(cand):
		# 冒号左边**不是**已知角色码 → 整行当旁白（含那个冒号）。
		# ⚠️ 但如果它**长得很像**角色码（纯 ASCII 字母、≤6 字），八成是笔误 ——
		# 不提醒的话把 `YY` 打成 `YG` 会静默变成旁白，肉眼极难发现。
		if _looks_like_code(cand):
			errors.append(_warn(lineno,
					"疑似角色码笔误 `%s`：不在角色表里，这一行已按**旁白**处理" % cand, line))
		return narration

	var body: String = line.substr(colon + 1)
	# 只吃掉冒号后的**一个**空格，其余原样保留（正文可能故意缩进）
	if body.begins_with(" "):
		body = body.substr(1)
	return {"op": "say", "speaker": cand, "body": body, "line": lineno, "raw": line}


## 行内第一个冒号的位置（半角 `:` 与全角 `：` 取更靠前的那个）。没有则 -1。
static func _first_colon(s: String) -> int:
	var a: int = s.find(":")
	var b: int = s.find("：")
	if a < 0:
		return b
	if b < 0:
		return a
	return mini(a, b)


## 「看起来像个角色码」：纯 ASCII 字母/下划线、不超过 6 字。
## 用来把「角色码笔误」和「正常的英文旁白」区分开 —— 中文旁白永远不会命中。
static func _looks_like_code(s: String) -> bool:
	if s.is_empty() or s.length() > 6:
		return false
	for i in range(s.length()):
		var c: String = s[i]
		var is_alpha: bool = (c >= "A" and c <= "Z") or (c >= "a" and c <= "z") or c == "_"
		if not is_alpha:
			return false
	return true


static func _err(lineno: int, msg: String, raw: String) -> Dictionary:
	return {"line": lineno, "severity": "error", "msg": msg, "raw": raw}


static func _warn(lineno: int, msg: String, raw: String) -> Dictionary:
	return {"line": lineno, "severity": "warning", "msg": msg, "raw": raw}
