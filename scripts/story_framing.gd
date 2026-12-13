extends RefCounted
## 立绘取景：**角色码 + 站位槽 → 屏幕上的 `position` / `scale`**。
##
## `road_test` 的站位是**手调**在场景里的（YY `(-38, 6)`、GZ `(403, 6)`、都是 `scale 0.6`）。
## 这一层把那两个手调值**算出来**，于是三个站位槽、八个角色都不用调，还能三人同框。
##
## 【公式】（`centered = false`，所以 `position` 就是画布左上角在屏幕上的位置）
##     scale      = 900 / 画布高
##     position.x = 槽位x − 内容框中心x × scale
##     position.y = 60      − 内容框顶y  × scale
##
## ⚠️ **按「内容框」摆，不是按画布** —— aligned 画布四周有透明留白（HB 顶部就留了
## 145px），按画布摆会整体偏下偏右，而且每个角色偏的还不一样。
##
## 【已对拍】用这套公式算 YY 左槽 = `-38.6`（road_test 手调 `-38`），
## GZ 右槽 = `402.4`（手调 `403`）—— 水平误差 0.6px，垂直 1.6px，scale 差 ≤0.009。
## 所以这不是新发明，是**对手调值的自动化重现**。
##
## 【为什么取景数字以 JSON 为准，不信运行时】`tools/align_portraits.py` 算内容框用
## **alpha ≥ 16**，而 Godot `get_used_rect()` 用 **alpha > 0**。对齐写盘只抹掉了
## alpha < 2 的雾，**残留 alpha 2..15 的一圈边光**会让 Godot 的框偏大。内容框顶是钉在
## 一个固定 y 上的，头顶多几像素 = 整个人下移，垂直方向最敏感。所以主来源是 `story/portrait_meta.json`
## （`tools/portrait_meta.py` 生成，和对齐脚本同一个阈值），运行时算只作开发期兜底。

const Assets := preload("res://scripts/story_assets.gd")

const META_PATH := "res://story/portrait_meta.json"

const DESIGN_W := 1280.0

## 缩放口径。**默认 `CONTENT_HEIGHT`** —— 这不是口味问题，是拿 road_test 的黄金值
## 对拍出来的结论：
##
##   * `CANVAS_HEIGHT` **过不了 5px 验收线**。YY 的内容框在画布上偏右（中心 x=775.5），
##     scale 从 0.6 变成 0.6085，横向误差被 775.5 放大成 **7.2px**。
##   * `CONTENT_HEIGHT` 算出 `-38.5`，误差 **0.5px**。因为它等价于给所有人统一 0.6 ——
##     实测 8 个角色的**内容高都是 1437~1440**（画布高却是 1450~1616，差 11%），
##     所以按内容高归一 ≈ road_test 的写法，顺带也不会让留白多的 HB（画布 1616）
##     比别人小 7%。
##   * `FIXED` 就是 road_test 的原文，留着当参照。
##
## 三档都留着：万一以后素材的画布被重新裁成一致的，`CANVAS_HEIGHT` 就又等价了。
enum ScaleMode {
	CANVAS_HEIGHT,   ## scale = 900 / 画布高（计划默认）
	CONTENT_HEIGHT,  ## 让「人物内容高」在屏幕上一致
	FIXED,           ## 所有人一个固定 scale
}

const TARGET_CANVAS_H := 900.0
## `CONTENT_HEIGHT` 口径的目标内容高：正好是 YY 在 road_test 的 0.6 下的内容高（1437×0.6）
const TARGET_CONTENT_H := 862.0

## 个别角色整体缩放的微调（**同比例**，不改内容框对齐逻辑）。
## 2026-11-01 用户先后要求「同比例缩小」→「在缩小基础上下沉」：
## AI 既有 0.85 的缩放，也有下面 `CHAR_Y_OFFSET` 的下沉，两者叠加。
const CHAR_SCALE := {
	"AI": 0.85,   # 艾茵：画风偏大，缩小 15%（再叠加下方下沉）
	"LL": 0.9,    # 铃兰：头身比略大，缩 10%（对齐鸽子的头部大小）
	"SF": 0.85,   # 索芙：内容高 1780（别人 1437~1440），按内容高归一后整个人偏大；
	              # 2026-11-04 用户要求「立绘调整一下缩放」，和艾茵同档 0.85
	              # （屏幕内容高 ≈ 862 × 0.85 ≈ 733，和 AI 一致）。
	# 无名祭司（NA/NB/NC 是同一张图的三个码，见 cast.txt）：
	# 2026-11-15 用户先要求「上界和其他人的立绘等高」，随后要求「同比放大，
	# 再下沉许多」→ ×1.5 + 下沉 150；用户看完说「下沉的有些厉害了，
	# 缩小一些再上浮一些」→ 回到 ×1.2 + 下沉 60（屏幕高 ≈ 1034，只露上半身）。
	"NA": 1.2,
	"NB": 1.2,
	"NC": 1.2,
}

## 个别角色的**整体垂直偏移**（设计像素，正数 = 越靠下）。
## 2026-11-01 用户先说「艾茵的立绘有点大了」，试过缩小 15% 后改成
## 「把艾茵立绘下沉一些就好了」→ 缩放恢复 1.0，只把 AI 整体下移 40px。
## 当夜用户又两次要求「再下沉一点点」→ 40 → 60。
## LL（铃兰）同样按「头部和鸽子齐平」下沉 40（她的内容框顶是耳朵，比鸽子高）。
## 这是「角色级」的垂直微调（只动 y，不动 scale）；全局手感仍然走 CONTENT_TOP。
const CHAR_Y_OFFSET := {
	"AI": 60.0,   # 2026-11-01 用户两次要求「再下沉一点点」：40 → 60
	"LL": 40.0,   # 铃兰：头部跟鸽子齐平
	"SF": 60.0,   # 索芙：2026-11-04 用户要求「下沉，和艾茵等高」
	# 无名祭司：配合上面 ×1.2 的放大整体下沉（缩放后内容是钉头顶的，
	# 不下沉就直接顶到画面上沿）。150 → 60（用户说下沉太厉害，上浮 90px）。
	"NA": 60.0,
	"NB": 60.0,
	"NC": 60.0,
}

## 默认口径。改这里 = 改全局手感，测试会对拍黄金值。
const DEFAULT_SCALE_MODE := ScaleMode.CONTENT_HEIGHT
const FIXED_SCALE_DEFAULT := 0.6
## 内容框顶对齐到这里。**数字越大 = 立绘越靠下（下沉）**。
##
## road_test 标定出来是 `20`（黄金值 `position.y = 6`）。2026-10-04 用户看完鸽子的入场
## 演出后要求「让立绘整体再下沉一些」，于是改成 `60`（全体下移 40px）。
## 要回到原来的取景，把这个数字改回 `20` 就行 —— 这是**唯一**一个垂直方向的旋钮，
## 八个角色、三个站位、所有演出一起动。
const CONTENT_TOP := 60.0
## 「还没上场」时往屏外推多少
const OFFSTAGE_MARGIN := 40.0

const SLOT_FRACTIONS := {"left": 1.0 / 3.0, "center": 0.5, "right": 2.0 / 3.0}

## 全失败时的兜底画布（没有纹理、没有 JSON 时用）。故意给个中性尺寸，别用 0。
const FALLBACK_CANVAS := Vector2i(1500, 1500)

static var scale_mode: int = DEFAULT_SCALE_MODE
static var fixed_scale: float = FIXED_SCALE_DEFAULT

## 角色码 → {canvas: Vector2i, content: Rect2i, source: String}
## 一开始是 JSON 的内容；运行时兜底算出来的结果也写回这里（就是「内存缓存」那一层）。
static var _metrics: Dictionary = {}
static var _loaded := false
static var _warned: Dictionary = {}


# ===========================================================================
#  取数（四层，永不死）
# ===========================================================================

static func ensure_meta() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(META_PATH):
		push_warning("取景：找不到 %s，将退回运行时计算（建议跑 tools/portrait_meta.py 生成）"
				% META_PATH)
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("取景：%s 解析失败，将退回运行时计算" % META_PATH)
		return
	for code: Variant in data:
		var e: Variant = data[code]
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var canvas: Vector2i = _to_vec2i(e.get("canvas", []))
		var content: Rect2i = _to_rect2i(e.get("content", []))
		if canvas.x <= 0 or canvas.y <= 0:
			continue
		_metrics[String(code).to_upper()] = {
			"canvas": canvas, "content": content, "source": "json",
		}


## 测试用：把缓存和「已加载」标记清掉，下次重新读 JSON。
static func reset_cache() -> void:
	_metrics.clear()
	_loaded = false
	_warned.clear()


## 拿一个角色的 `{canvas, content, source}`。
## 依次试：JSON（主来源）→ 运行时 `get_used_rect()` → 整块画布兜底。**不返回空**。
static func metrics_of(code: String) -> Dictionary:
	var c := code.to_upper()
	ensure_meta()
	if _metrics.has(c):
		return _metrics[c]

	var m: Dictionary = _metrics_from_runtime(c)
	if not m.is_empty():
		_warn_once(c, "取景：%s 不在 %s 里，退回运行时 get_used_rect()（数值可能比 JSON 偏大）"
				% [c, META_PATH])
		_metrics[c] = m
		return m

	_warn_once(c, "取景：%s 既没有内容框数据、也没有立绘 —— 退回按整块画布对齐" % c)
	m = {
		"canvas": FALLBACK_CANVAS,
		"content": Rect2i(Vector2i.ZERO, FALLBACK_CANVAS),
		"source": "fallback",
	}
	_metrics[c] = m
	return m


## 运行时兜底。拿不到内容框时**至少把画布尺寸带回来**（比什么都没有强）。
static func _metrics_from_runtime(code: String) -> Dictionary:
	var path: String = Assets.portrait_path(code, "0.1")
	if path.is_empty():
		return {}
	var tex: Texture2D = load(path)
	if tex == null:
		return {}
	var size: Vector2i = Vector2i(tex.get_size())
	if size.x <= 0 or size.y <= 0:
		return {}
	var img: Image = tex.get_image()
	# 压缩过的图（VRAM 压缩会这样）`get_used_rect()` 不可信 —— 宁可用整块画布
	if img == null or img.is_empty() or img.is_compressed():
		return {
			"canvas": size, "content": Rect2i(Vector2i.ZERO, size),
			"source": "runtime-canvas-only",
		}
	return {
		"canvas": Vector2i(img.get_width(), img.get_height()),
		"content": img.get_used_rect(),
		"source": "runtime",
	}


# ===========================================================================
#  取景
# ===========================================================================

## 角色站在某个槽位时的 `{position, scale, slot_x}`。
static func frame(code: String, slot: String = "center") -> Dictionary:
	var m: Dictionary = metrics_of(code)
	var canvas: Vector2i = m["canvas"]
	var content: Rect2i = m["content"]
	var s: float = _scale_for(canvas, content) * char_scale_mult(code)
	var center_x: float = content.position.x + content.size.x * 0.5
	var sx: float = slot_x(slot)
	return {
		"position": Vector2(float(sx - center_x * s),
				float(CONTENT_TOP - content.position.y * s + char_y_offset(code))),
		"scale": s,
		"slot_x": sx,
	}


## 站位槽 → 设计像素 x。三档命名槽是左 1/3、中 1/2、右 2/3（= 426.7 / 640 / 853.3）。
##
## 也认**比例写法**（`2/5` → 512.0、`40%` → 512.0）—— 分镜要「左 2/5」这种刻度时用。
## 两种写法走的是同一条 `DESIGN_W * 比例`，命名槽只是查表拿比例而已。
static func slot_x(slot: String) -> float:
	var key: String = Assets.slot_of(slot)
	if key != "":
		return DESIGN_W * float(SLOT_FRACTIONS[key])
	var frac: float = Assets.position_fraction(slot)
	if frac >= 0.0:
		return DESIGN_W * frac
	push_warning("取景：认不出的站位 `%s`，按中间处理" % slot)
	return DESIGN_W * 0.5


## 给定站位横坐标，角色该**从哪一侧**滑入 —— 左半屏从左进，右半屏从右进。
## 给 `story_stage.show_char(enter="slide")` 用。
##
## ⚠️ 这里**按算出来的 x 判**，不是按槽名。`@show gz 2/5` 这类比例站位在
## `SLOT_Z` / 「是不是 left」里都没有名字，按槽名判会把左边的人判成从右边进来。
static func entry_side_for_x(x: float) -> String:
	return "left" if x < DESIGN_W * 0.5 else "right"


## 「还没上场」的横坐标。`centered = false`，所以往右推出屏幕边界就够了，不用算半宽。
static func offstage_x(code: String, side: String = "right") -> float:
	var m: Dictionary = metrics_of(code)
	var s: float = _scale_for(m["canvas"], m["content"]) * char_scale_mult(code)
	if side == "left":
		return -float(m["canvas"].x) * s - OFFSTAGE_MARGIN
	return DESIGN_W + OFFSTAGE_MARGIN


## 角色级缩放微调。不在 `CHAR_SCALE` 里的角色 = 1.0（数值完全不变）。
static func char_scale_mult(code: String) -> float:
	return float(CHAR_SCALE.get(code.to_upper(), 1.0))


## 角色级垂直偏移。不在 `CHAR_Y_OFFSET` 里的角色 = 0（数值完全不变）。
static func char_y_offset(code: String) -> float:
	return float(CHAR_Y_OFFSET.get(code.to_upper(), 0.0))


static func _scale_for(canvas: Vector2i, content: Rect2i) -> float:
	match scale_mode:
		ScaleMode.CONTENT_HEIGHT:
			if content.size.y > 0:
				return TARGET_CONTENT_H / float(content.size.y)
		ScaleMode.FIXED:
			return fixed_scale
	if canvas.y > 0:
		return TARGET_CANVAS_H / float(canvas.y)
	return fixed_scale


## 调试/对拍用：一行把三角色的取景念出来。
static func describe(code: String) -> String:
	var m: Dictionary = metrics_of(code)
	var parts: Array[String] = []
	for slot: String in ["left", "center", "right"]:
		var f: Dictionary = frame(code, slot)
		parts.append("%s(%.1f, %.1f)" % [slot, f["position"].x, f["position"].y])
	var f0: Dictionary = frame(code, "center")
	return "%s  canvas=%s content=%s  scale=%.4f  [%s]  src=%s" % [
		code.to_upper(), str(m["canvas"]), str(m["content"]),
		f0["scale"], ", ".join(parts), m["source"],
	]


# ===========================================================================
#  小工具
# ===========================================================================

static func _warn_once(key: String, msg: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning(msg)


static func _to_vec2i(a: Variant) -> Vector2i:
	if typeof(a) == TYPE_ARRAY and (a as Array).size() >= 2:
		return Vector2i(int(a[0]), int(a[1]))
	return Vector2i.ZERO


static func _to_rect2i(a: Variant) -> Rect2i:
	if typeof(a) == TYPE_ARRAY and (a as Array).size() >= 4:
		return Rect2i(int(a[0]), int(a[1]), int(a[2]), int(a[3]))
	return Rect2i()
