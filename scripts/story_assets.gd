extends RefCounted
## 素材名解析：**短名 → `res://` 路径**。
##
## 工程里原来没有素材索引，所有路径都是写死的 `res://`。这一层把「剧本里写
## `@bg road` / `@show gz right`」翻译成真实文件路径，并**在加载期一次性报告**
## 找不到的东西（见 `validate()`），而不是演到一半才逐条报。
##
## 【为什么靠扫盘而不是维护一份清单】素材目录才是唯一事实来源。清单文件会过期，
## 扫盘不会。代价是每次进程启动扫一遍目录（几十个文件，可忽略）。
##
## 【为什么扫描时记「真实文件名」而不是拼路径】立绘里有
## `aligned/difference/YY0.8.png` —— 全库唯一漏了 `-rm` 后缀的文件。记真实文件名
## 就**一条特判都不用写**；拼路径的话就得为它开一个分支，而且以后再来一个特例
## 又得加一条。

const ROOT := "res://Background_resource"
const PORTRAIT_DIR := ROOT + "/character/aligned"
const PORTRAIT_DIFF_DIR := PORTRAIT_DIR + "/difference"
const BG_DIR := ROOT + "/scene/game"
## 事件 CG 目录。和背景一个约定：原图在 `cg/`，游戏读 `cg/game/` 里那份
## （`tools/fit_cg.py` 统一裁成 2560×1440）。
const CG_DIR := ROOT + "/cg/game"
## 音效目录 —— `tools/gen_ui_sfx.py` 合成的那批短音（全是 `.wav`）。
const SFX_DIR := ROOT + "/sfx"
## 长音频目录 —— 语音 / 广播 / 站台报站这类，人手工丢进来的。
## ⚠️ `@sfx` **两个目录都找**（先 sfx/ 后 audio/），所以剧本里不用写目录名。
## 用户 2026-10-04 把 `railway_station.mp3` 放在这儿。
const AUDIO_DIR := ROOT + "/audio"
## `@sfx` 认的扩展名，**按这个顺序**找（同名时前者优先）。
## `.mp3` 是给 audio/ 那批用的；Godot 侧由 AudioStreamMP3 解码，不用转 wav。
const SFX_EXTS: Array[String] = ["wav", "mp3", "ogg"]

const STORY_DIR := "res://story"
const CAST_PATH := STORY_DIR + "/cast.txt"
const EXPR_PATH := STORY_DIR + "/expressions.txt"

## 立绘文件名：两个大写字母 + 版本号 +（可选的 `-rm`）。
## 只扫 `aligned/`，**不要碰 `character/game/`** —— 那边基准和差分的画布差 1~15px，
## 混用切表情会跳位（`aligned/` 就是 `align_portraits.py` 为修这个而生的）。
const PORTRAIT_RE := "^([A-Z]{2})(\\d+\\.\\d+)(?:-rm)?$"
const VERSION_RE := "^\\d+\\.\\d+$"
const BG_VERSION_RE := "^(.*)-\\d+\\.\\d+$"
const BG_NUMBER_RE := "^(.*?)-(\\d+)$"

## 站位槽。剧本里**中英文都能写**（`left` / `左`），统一归一到这三个。
const SLOTS: Array[String] = ["left", "center", "right"]

static var _indexed := false
## "GZ" -> {"0.1": "res://…/GZ0.1-rm.png", "1.0": "res://…/GZ1.0-rm.png"}
static var _portrait_files: Dictionary = {}
## "road-1-0.1" -> path ；"road-1" -> path ；"road" -> [path, …]（按编号升序）
static var _bg_full: Dictionary = {}
static var _bg_numbered: Dictionary = {}
static var _bg_family: Dictionary = {}
## "WXG-1-ol" -> path（小写键，查的时候大小写不敏感）
static var _cg_files: Dictionary = {}


# ===========================================================================
#  索引
# ===========================================================================

## 扫一次素材目录。幂等。测试里想重扫用 `reset_index()`。
static func ensure_index() -> void:
	if _indexed:
		return
	_indexed = true
	_portrait_files.clear()
	_bg_full.clear()
	_bg_numbered.clear()
	_bg_family.clear()
	_cg_files.clear()
	_scan_portraits(PORTRAIT_DIR)
	_scan_portraits(PORTRAIT_DIFF_DIR)
	_scan_backgrounds()
	_scan_cgs()


static func reset_index() -> void:
	_indexed = false
	ensure_index()


## 目录里的**逻辑文件名**。
##
## ⚠️ 导出后 PCK 里没有原始素材：立绘 / 背景 / 音效只剩 `xxx.png.import`
## 这种导入侧文件，`DirAccess` 也只列得出它们。直接按 `.png` 过滤会**一条都
## 扫不到** —— 导出包里剧本校验就会报「有立绘的只有：（空）」，游戏里所有
## 立绘和背景都不出现。编辑器里则相反：真文件在，`.import` 是兄弟文件。
##
## 这里统一剥掉 `.import` / `.remap`，让两种运行方式看到同一份名字；
## 加载仍走原文件名（Godot 的 remap 会让 `load("res://x.png")` 在导出包里
## 照样命中 `.godot/imported/…ctex`）。
static func _files_in(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	var seen: Dictionary = {}
	for raw: String in DirAccess.get_files_at(dir):
		var f: String = raw
		if f.ends_with(".import"):
			f = f.substr(0, f.length() - 7)
		elif f.ends_with(".remap"):
			f = f.substr(0, f.length() - 6)
		if seen.has(f):
			continue
		seen[f] = true
		out.append(f)
	return out


static func _scan_portraits(dir: String) -> void:
	var re: RegEx = RegEx.create_from_string(PORTRAIT_RE)
	for f in _files_in(dir):
		if not f.ends_with(".png"):
			continue
		var m: RegExMatch = re.search(f.substr(0, f.length() - 4))
		if m == null:
			continue
		var code: String = m.get_string(1)
		var ver: String = m.get_string(2)
		var by_ver: Dictionary = _portrait_files.get(code, {})
		by_ver[ver] = dir + "/" + f
		_portrait_files[code] = by_ver


static func _scan_backgrounds() -> void:
	var vre: RegEx = RegEx.create_from_string(BG_VERSION_RE)
	var nre: RegEx = RegEx.create_from_string(BG_NUMBER_RE)
	var families: Dictionary = {}          # "road" -> [{path, num}, …]
	for f in _files_in(BG_DIR):
		if not f.ends_with(".png"):
			continue
		var path: String = BG_DIR + "/" + f
		var stem: String = f.substr(0, f.length() - 4)     # road-1-0.1
		_bg_full[stem.to_lower()] = path

		var numbered: String = stem                        # road-1
		var vm: RegExMatch = vre.search(stem)
		if vm != null:
			numbered = vm.get_string(1)
			_bg_numbered[numbered.to_lower()] = path

		var family: String = numbered                      # road
		var num: int = 0
		var nm: RegExMatch = nre.search(numbered)
		if nm != null:
			family = nm.get_string(1)
			num = int(nm.get_string(2))
		var key: String = family.to_lower()
		var list: Array = families.get(key, [])
		list.append({"path": path, "num": num})
		families[key] = list

	# 多义族（只有 `bedroom` 一族有 4 张）按编号升序 —— **必须确定性**，不能随机。
	for key in families:
		var list: Array = families[key]
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.num < b.num)
		var paths: Array = []
		for e in list:
			paths.append(e.path)
		_bg_family[key] = paths


## CG 名就是文件名去掉扩展名（`WXG-1-ol.png` → `@cg WXG-1-ol`）。
## **不做族名/编号归并** —— CG 是一张一张的事件图，没有「road 有三张」那种族概念，
## 归并只会让 `@cg cg-1` 这种写法悄悄指向别的东西。
static func _scan_cgs() -> void:
	var dir: String = CG_DIR
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in _files_in(dir):
		if not f.ends_with(".png"):
			continue
		_cg_files[f.substr(0, f.length() - 4).to_lower()] = dir + "/" + f


# ===========================================================================
#  查询
# ===========================================================================

static func portrait_path(code: String, ver: String) -> String:
	ensure_index()
	var by_ver: Dictionary = _portrait_files.get(code.strip_edges().to_upper(), {})
	return by_ver.get(ver.strip_edges(), "")


## 该角色**实际存在**的版本号，升序。用于报错时列出「可用的有哪些」。
static func portrait_versions(code: String) -> Array:
	ensure_index()
	var by_ver: Dictionary = _portrait_files.get(code.strip_edges().to_upper(), {})
	var out: Array = by_ver.keys()
	out.sort_custom(func(a: String, b: String) -> bool: return a.to_float() < b.to_float())
	return out


static func all_codes() -> Array:
	ensure_index()
	var out: Array = _portrait_files.keys()
	out.sort()
	return out


## 背景：**全名 > 编号名 > 族名**。
##   `@bg road`        → 族名，命中 `road-1-0.1`
##   `@bg bedroom-2`   → 编号名
##   `@bg bedroom`     → 族名多义 → 取编号最小的 `bedroom-1`，并 push_warning
static func background_path(name: String) -> String:
	ensure_index()
	var key: String = name.strip_edges().to_lower()
	if _bg_full.has(key):
		return _bg_full[key]
	if _bg_numbered.has(key):
		return _bg_numbered[key]
	if _bg_family.has(key):
		var list: Array = _bg_family[key]
		if list.size() > 1:
			push_warning("背景 `%s` 有 %d 个变体，取编号最小的：%s"
					% [name, list.size(), str(list[0])])
		return list[0]
	return ""


## `@bg` 的特例名字：**不查文件**，意思是「回到没有背景的全黑」。
## 也就是开场那种画面：全黑 + 上下两条白线的文本框（`dialog_box.gd` 的 `BLACK` 版面）。
##
## ⚠️ 本函数只回答「这个名字是不是特例」，**怎么演**在 `story_director._do_no_bg()`。
## ⚠️ 故意**不收 `black`** —— 那是个很自然会出现的背景族名（`black-1-0.1.png`），
## 收进来就会和真素材打架。
const NO_BG_NAMES: Array[String] = ["none", "off", "无", "黑屏", "全黑", "没有"]


static func is_no_background(name: String) -> bool:
	return name.strip_edges().to_lower() in NO_BG_NAMES


## CG 短名 → 文件路径。找不到返回 `""`（调用方负责报错 + 跳过，不崩）。
static func cg_path(name: String) -> String:
	ensure_index()
	return _cg_files.get(name.strip_edges().to_lower(), "")


## 报错时用的「有哪些 CG」清单。
static func available_cgs() -> Array:
	ensure_index()
	var out: Array = _cg_files.keys()
	out.sort()
	return out


## `@cg` 的特例名字：**收起 CG**。词表和 `@bg none` 共用（`none` / `off` / `无` …）
## —— 对写正文的人来说，「撤掉画面上的东西」就是同一个词，没必要记两套。
static func is_no_cg(name: String) -> bool:
	return is_no_background(name)


## 报错时用的「有哪些可写」清单（族名 + 编号名，都列出来）。
static func available_backgrounds() -> Array:
	ensure_index()
	var out: Array = _bg_family.keys()
	out.sort()
	for k in _bg_numbered.keys():
		out.append(k)
	return out


## 短名 → 音频文件路径。找 `sfx/`（先）和 `audio/`（后），各试 `wav / mp3 / ogg`。
## 找不到返回 `""`（调用方负责报错 + 跳过，不崩）。
##
## 【为什么两个目录都找】`sfx/` 是生成器产出的短音，`audio/` 是人丢进来的长音频；
## 对剧本来说两者都是「放个声音」，没必要让写正文的人记目录。**同名时 `sfx/` 优先**。
##
## ⚠️ 导出包里音频是**导入资源**：`FileAccess.file_exists("x.wav")` 是 false
## （磁盘上只剩 `x.wav.import`），但 `ResourceLoader.exists()` / `load()` 走 remap
## 能命中。所以两个都要问 —— 只问 FileAccess 会让导出后所有音效都「不存在」。
static func sfx_path(name: String) -> String:
	var n: String = name.strip_edges()
	if n.is_empty():
		return ""
	for dir: String in [SFX_DIR, AUDIO_DIR]:
		for ext: String in SFX_EXTS:
			var p: String = "%s/%s.%s" % [dir, n, ext]
			if FileAccess.file_exists(p) or ResourceLoader.exists(p):
				return p
	return ""


# ===========================================================================
#  角色表 / 表情别名
# ===========================================================================

## 读 `story/cast.txt` → `{code: {"name": String, "affil": String, "color": String}}`
##
## 第三段 `color` 是**角色名的显示颜色**（原样存字符串，要用了再 `name_color()` 解析）。
## 不写 = 空串 = 用主题默认色。
static func load_cast(path: String = CAST_PATH) -> Dictionary:
	var out: Dictionary = {}
	for line in _data_lines(path):
		var eq: int = line.find("=")
		if eq <= 0:
			continue
		var code: String = line.substr(0, eq).strip_edges().to_upper()
		var parts: PackedStringArray = line.substr(eq + 1).split("|", true, 2)
		var disp: String = parts[0].strip_edges() if parts.size() > 0 else ""
		var affil: String = parts[1].strip_edges() if parts.size() > 1 else ""
		var color: String = parts[2].strip_edges() if parts.size() > 2 else ""
		if disp.is_empty():
			disp = code
		out[code] = {"name": disp, "affil": affil, "color": color}
	return out


## 角色名颜色的「人话名字」→ 十六进制。`cast.txt` 第三段可以写这些，也可以直接写
## `#RRGGBB`。认不出来返回空串（= 用主题默认色，并让 `load_cast` 那边不用管）。
const NAME_COLORS := {
	"淡红": "#ff8a80",
	"红": "#ff5252",
	"淡蓝": "#82b1ff",
	"淡绿": "#b9f6ca",
	"淡金": "#ffd180",
	"紫": "#ce93d8",
	"白": "#ffffff",
	"灰": "#bdbdbd",
}


## 颜色记号 → `Color`。写 `""` / 认不出来返回 `null`（**不是** `Color()`，
## 那样会画出黑色名字 —— 调用方要能区分「没指定」和「指定成黑」）。
static func name_color(token: String) -> Variant:
	var t: String = token.strip_edges()
	if t.is_empty():
		return null
	if t.begins_with("#"):
		return Color(t) if Color.html_is_valid(t) else null
	if NAME_COLORS.has(t):
		return Color(NAME_COLORS[t])
	return null


## 读 `story/expressions.txt` → `{code: {alias: version}}`
static func load_expressions(path: String = EXPR_PATH) -> Dictionary:
	var out: Dictionary = {}
	for line in _data_lines(path):
		var eq: int = line.find("=")
		if eq <= 0:
			continue
		var lhs: String = line.substr(0, eq).strip_edges()
		var ver: String = line.substr(eq + 1).strip_edges()
		var dot: int = lhs.find(".")
		if dot <= 0:
			continue
		var code: String = lhs.substr(0, dot).strip_edges().to_upper()
		var alias: String = lhs.substr(dot + 1).strip_edges().to_lower()
		var m: Dictionary = out.get(code, {})
		m[alias] = ver
		out[code] = m
	return out


## 把 `@expr gz shock` 里的 `shock` 翻成版本号 `1.0`。
## 认不出来返回 `""`（调用方负责降级 + 报错）。
static func expression_version(code: String, token: String, expressions: Dictionary) -> String:
	var t: String = token.strip_edges()
	if t.is_empty():
		return "0.1"
	if _is_version(t):
		return t
	var low: String = t.to_lower()
	if low == "normal" or low == "base":
		return "0.1"
	var aliases: Dictionary = expressions.get(code.strip_edges().to_upper(), {})
	return aliases.get(low, "")


static func _is_version(s: String) -> bool:
	return RegEx.create_from_string(VERSION_RE).search(s) != null


## 站位归一：`left` / `左` / `l` 都行。认不出来返回 `""`。
static func slot_of(token: String) -> String:
	var t: String = token.strip_edges().to_lower()
	match t:
		"left", "l", "左":
			return "left"
		"center", "centre", "c", "mid", "middle", "中", "中间":
			return "center"
		"right", "r", "右":
			return "right"
	return ""


## 位置 token → **屏幕比例**（0..1）。认两种写法：
##   `2/5`  → 0.4   （分数）
##   `40%`  → 0.4   （百分比）
## 认不出来返回 `-1.0`（调用方负责降级 + 报错）。
##
## 【为什么不是命名槽就够了】三个槽只覆盖 1/3、1/2、2/3。分镜里想要
## 「左 2/5」这种刻度就得能量化表达，否则每加一个位置就要改 `SLOT_FRACTIONS`。
##
## ⚠️ **故意不认裸小数** `0.4`：`@show gz 0.4` 里的 `0.4` 已经是「版本号 0.4」
## （见 `VERSION_RE`），同一个 token 兼作两种意思就有了二义性。要精确位置
## 就写 `2/5` 或 `40%` —— 好认，也不会和版本号撞车。
##
## ⚠️ 越界的**不 clamp**：`@move gz 3/2` 是写法错误，该报出来，
## 不该悄悄挪到最右边 —— 静默纠正比报错难查得多。
static func position_fraction(token: String) -> float:
	var t: String = token.strip_edges()
	if t.is_empty():
		return -1.0

	if t.ends_with("%"):
		var p: String = t.substr(0, t.length() - 1).strip_edges()
		if not p.is_valid_float():
			return -1.0
		return _frac_in_range(p.to_float() / 100.0)

	var slash: int = t.find("/")
	if slash <= 0 or slash >= t.length() - 1:
		return -1.0
	var a: String = t.substr(0, slash).strip_edges()
	var b: String = t.substr(slash + 1).strip_edges()
	if not a.is_valid_float() or not b.is_valid_float():
		return -1.0
	var den: float = b.to_float()
	if is_zero_approx(den):
		return -1.0
	return _frac_in_range(a.to_float() / den)


## 比例必须落在 `[0,1]` 才算数（理由见 `position_fraction` 的注释）。
static func _frac_in_range(f: float) -> float:
	return f if f >= 0.0 and f <= 1.0 else -1.0


## 这个 token 能不能当「站位」用 —— 命名槽（`left` / `中`）**或**比例（`2/5` / `40%`）。
## `validate()` 和 `story_framing.slot_x()` 都走它，**别在别处再判一遍**。
static func is_position(token: String) -> bool:
	return slot_of(token) != "" or position_fraction(token) >= 0.0


## 入场/退场方式归一：`fade` / `淡入` / `none` / `无` …
static func enter_mode_of(token: String) -> String:
	var t: String = token.strip_edges().to_lower()
	match t:
		"fade", "淡入", "淡出":
			return "fade"
		"slide", "滑入", "滑出":
			return "slide"
		"none", "无", "直接":
			return "none"
	return ""


static func _data_lines(path: String) -> Array:
	var out: Array = []
	if not FileAccess.file_exists(path):
		return out
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	var text: String = f.get_as_text()
	f.close()
	for raw in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		var line: String = raw.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		out.append(line)
	return out


# ===========================================================================
#  加载期校验
# ===========================================================================

## 走一遍解析出来的指令，把所有「引用不到东西」的问题**一次性**收齐。
##
## 返回 `Array[Dictionary]`，每条 `{line:int, severity:"error"|"warning", msg:String}`。
## ⚠️ 这里**只报告不修改** —— 演出时另有降级逻辑（`story_director.gd`），
## 两者互不依赖：校验是为了「写正文时一眼看到所有笔误」，降级是为了「别崩」。
static func validate(directives: Array, cast: Dictionary, expressions: Dictionary) -> Array:
	ensure_index()
	var problems: Array = []
	for d in directives:
		var op: String = d.get("op", "")
		var args: Array = d.get("args", [])
		var lineno: int = d.get("line", 0)
		match op:
			"bg":
				_need_args(problems, lineno, op, args, 1)
				# ⚠️ 特例名（`none` / `黑屏` …）**不查文件** —— 它本来就不是素材，
				# 是「回到全黑」的意思。漏这个判断的话 `@bg none` 会被报「背景不存在」。
				if args.size() >= 1 and not is_no_background(args[0]) \
						and background_path(args[0]) == "":
					problems.append(_problem(lineno, "error",
							"背景 `%s` 不存在。可写的有：%s，或者 `none`(=回到全黑)"
							% [args[0], _join(available_backgrounds())]))
			"cg":
				_need_args(problems, lineno, op, args, 1)
				# 和 `@bg none` 一样：特例名不查文件。
				if args.size() >= 1 and not is_no_cg(args[0]) and cg_path(args[0]) == "":
					problems.append(_problem(lineno, "error",
							"CG `%s` 不存在。可写的有：%s，或者 `none`(=收起 CG)"
							% [args[0], _join(available_cgs())]))
			"show":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1:
					_check_portrait(problems, lineno, args[0], _show_version(args), cast,
							expressions, "上立绘")
					if args.size() >= 2 and not is_position(args[1]) and not _is_version(args[1]):
						problems.append(_problem(lineno, "warning",
								"`@show` 第二个参数 `%s` 既不是站位(%s)、也不是比例(2/5 或 40%%)、也不是版本号，已当站位处理"
								% [args[1], _join(SLOTS)]))
			"expr":
				_need_args(problems, lineno, op, args, 2)
				if args.size() >= 2:
					_check_portrait(problems, lineno, args[0], args[1], cast, expressions, "换表情")
			"hide", "focus", "dim", "nudge":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1:
					_check_code_known(problems, lineno, args[0], cast)
			"shake":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1 and args[0].to_lower() != "screen" and args[0].to_lower() != "全屏":
					_check_code_known(problems, lineno, args[0], cast)
			"move":
				_need_args(problems, lineno, op, args, 2)
				if args.size() >= 2:
					_check_code_known(problems, lineno, args[0], cast)
					if not is_position(args[1]):
						problems.append(_problem(lineno, "error",
								"`@move` 的站位 `%s` 不认识，只能是 %s 或比例（2/5、40%%）"
								% [args[1], _join(SLOTS)]))
			"sfx":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1 and sfx_path(args[0]) == "":
					problems.append(_problem(lineno, "error",
							"音效 `%s` 不存在。可写的有：%s" % [args[0], _join(_list_sfx())]))
			"wait":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1 and not args[0].is_valid_float():
					problems.append(_problem(lineno, "error",
							"`@wait` 要一个秒数，给的是 `%s`" % args[0]))
			"speed":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1 and args[0].to_lower() != "reset" and not args[0].is_valid_float():
					problems.append(_problem(lineno, "error",
							"`@speed` 要一个数（字/秒）或 reset，给的是 `%s`" % args[0]))
			"size":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1 and args[0].to_lower() != "reset" and not args[0].is_valid_float():
					problems.append(_problem(lineno, "error",
							"`@size` 要一个字号（像素）或 reset，给的是 `%s`" % args[0]))
			"zoom":
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1 and str(args[0]).to_lower() != "reset" \
						and not str(args[0]).is_valid_float():
					problems.append(_problem(lineno, "error",
							"`@zoom` 要一个倍率（如 1.15）或 reset，给的是 `%s`" % args[0]))
			"term":
				# `@term <子命令> ...` —— 只查子命令和三个数字键。
				# 文案（print/dots 后面的东西）不校验，爱写什么写什么。
				_need_args(problems, lineno, op, args, 1)
				if args.size() >= 1:
					var sub: String = str(args[0]).strip_edges().to_lower()
					if not ["open", "close", "clear", "print", "dots", "progress",
							"countdown", "count", "error"].has(sub):
						problems.append(_problem(lineno, "error",
								"`@term` 的子命令 `%s` 不认识（open/close/clear/print/dots/progress/countdown/count/error）"
								% args[0]))
					for i in range(1, args.size()):
						var tok: String = str(args[i])
						var eq: int = tok.find("=")
						if eq <= 0:
							continue
						var key: String = tok.substr(0, eq).to_lower()
						# `done=` 是文案，不要求数字；别的键写错了由 KV_ALLOWED 兜。
						if key in ["total", "dur", "width"] \
								and not tok.substr(eq + 1).is_valid_float():
							problems.append(_problem(lineno, "error",
									"`@term` 的 `%s=` 要一个数，给的是 `%s`"
									% [key, tok.substr(eq + 1)]))
			"title":
				# 全黑标题卡：正文整段是文字（`off` = 收起）。没字就是写漏了。
				_need_args(problems, lineno, op, args, 1)
			"morse":
				# 一个参数都不吃（时长/密码全在脚本里）。多写的很可能是记混了指令名。
				if args.size() > 0:
					problems.append(_problem(lineno, "warning",
							"`@morse` 不吃参数，多出来的 `%s` 会被忽略" % args[0]))
			"files":
				# `@files open [quit=off]` / `close` / `allowquit` / `waitdir <名>` / `awaitquit`。
				var subs := PackedStringArray(
						["open", "close", "allowquit", "waitdir", "awaitquit"])
				if args.size() >= 1 and not subs.has(str(args[0]).strip_edges().to_lower()):
					problems.append(_problem(lineno, "error",
							"`@files` 的子命令 `%s` 不认识（%s）"
							% [args[0], "/".join(subs)]))
				elif args.size() >= 1 and str(args[0]).strip_edges().to_lower() == "waitdir" \
						and args.size() < 2:
					problems.append(_problem(lineno, "error",
							"`@files waitdir` 少了文件夹名（例：`@files waitdir final_record`）"))
			"name":
				# `@name <码> <显示名> [所属]` —— 只查角色码在不在角色表里。
				# **不能走 `_check_code_known()`**：它要求有立绘，而 @name 正是
				# 给「只出声、不上台」的人也适用的。同时 new 一类的笔误要尽早报出来。
				_need_args(problems, lineno, op, args, 2)
				if args.size() >= 1 and not cast.has(args[0].strip_edges().to_upper()):
					problems.append(_problem(lineno, "error",
							"`@name` 的角色码 `%s` 不在角色表里（见 story/cast.txt）" % args[0]))
	return problems


## `@show <码> [站位] [版本]` —— 版本可能在 args[1] 或 args[2]。
static func _show_version(args: Array) -> String:
	for i in range(1, mini(args.size(), 3)):
		var a: String = args[i]
		if slot_of(a) != "":
			continue
		if _is_version(a) or a.to_lower() in ["normal", "base"]:
			return a
	return "0.1"


static func _check_code_known(problems: Array, lineno: int, code: String, cast: Dictionary) -> void:
	var c: String = code.strip_edges().to_upper()
	if _portrait_files.has(c):
		return
	if cast.has(c):
		problems.append(_problem(lineno, "error",
				"角色 `%s` 在角色表里，但**没有立绘**。有立绘的只有：%s"
				% [code, _join(all_codes())]))
	else:
		problems.append(_problem(lineno, "error",
				"角色 `%s` 既不在角色表（story/cast.txt）里，也没有立绘。有立绘的只有：%s"
				% [code, _join(all_codes())]))


static func _check_portrait(problems: Array, lineno: int, code: String, token: String,
		cast: Dictionary, expressions: Dictionary, what: String) -> void:
	var c: String = code.strip_edges().to_upper()
	if not _portrait_files.has(c):
		_check_code_known(problems, lineno, code, cast)
		return
	if not cast.has(c):
		problems.append(_problem(lineno, "warning",
				"角色 `%s` 有立绘但不在角色表里 —— 上得了场，但**说不了话**" % code))
	var ver: String = expression_version(c, token, expressions)
	if ver.is_empty():
		problems.append(_problem(lineno, "error",
				"%s：`%s` 不是版本号，也不是 story/expressions.txt 里 `%s` 的别名"
				% [what, token, c]))
		return
	if not _portrait_files[c].has(ver):
		problems.append(_problem(lineno, "error",
				"%s：%s 没有版本 `%s`。它有的是：%s"
				% [what, c, ver, _join(portrait_versions(c))]))


static func _need_args(problems: Array, lineno: int, op: String, args: Array, n: int) -> void:
	if args.size() < n:
		problems.append(_problem(lineno, "error",
				"`@%s` 至少需要 %d 个参数，只给了 %d 个" % [op, n, args.size()]))


## 报错时用的「有哪些可写」清单。**两个目录都列**（`sfx_path` 就找这两处），
## 否则用户把文件丢进 `audio/` 却看到「可写的有：type_tick / …」会一头雾水。
static func _list_sfx() -> Array:
	var out: Array = []
	for dir: String in [SFX_DIR, AUDIO_DIR]:
		for f in _files_in(dir):
			var dot: int = f.rfind(".")
			if dot <= 0 or not (f.substr(dot + 1).to_lower() in SFX_EXTS):
				continue
			out.append(f.substr(0, dot))
	out.sort()
	return out


static func _problem(lineno: int, severity: String, msg: String) -> Dictionary:
	return {"line": lineno, "severity": severity, "msg": msg}


static func _join(arr: Array) -> String:
	var parts: Array = []
	for a in arr:
		parts.append(str(a))
	return " / ".join(parts)


## 把校验结果排成人能读的一份报告。`errors` 与 `warnings` 分开数。
static func format_report(problems: Array, source: String) -> String:
	var errs: Array = []
	var warns: Array = []
	for p in problems:
		if p.severity == "error":
			errs.append(p)
		else:
			warns.append(p)
	if errs.is_empty() and warns.is_empty():
		return "[剧本] %s 校验通过" % source
	var lines: Array = ["[剧本] %s —— %d 个错误，%d 个提醒" % [source, errs.size(), warns.size()]]
	for p in problems:
		lines.append("  第 %d 行 [%s] %s" % [p.line, p.severity, p.msg])
	return "\n".join(lines)
