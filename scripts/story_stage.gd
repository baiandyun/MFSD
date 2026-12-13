extends Node2D
## 立绘托管 + 演出原语。**从 `road_test.gd` 平移到这里的**，行为逐项对齐。
##
## 这一层只管「画面上的立绘怎么动」，**不知道剧本、不知道对话、不知道点击** ——
## 那些在 `story_director.gd` 里。分开的好处是：想单独调一段演出，写个临时脚本
## 直接 `stage.show_char("gz","right","1.0","slide")` 就能看，不用跑整章。
##
## 【和 road_test 的关系】road_test 把 YY / GZ 两个 Sprite2D **写死在场景里**、
## 站位手调；这里按角色码**动态造 Sprite2D**，位置由 `story_framing.gd` 算。
## 所以从两人固定位升级成「任意人、任意槽、三人同框」，而视觉一致
## （见 `story-framing-numbers` 的对拍：YY/GZ 与手调值差 ≤0.5px）。
##
## ⚠️ 动态造的 Sprite2D **必须显式**设三样，漏一样就是肉眼可见的 bug：
##   * `centered = false` —— 否则 `position` 是画布**中心**，framing 算的全错
##   * `texture_filter = 2`（LINEAR）—— 项目默认是 0(Nearest)，插画会出锯齿
##   * `z_index` —— 按槽位定（左 1 / 中 2 / 右 3），复刻 road_test 的 YY=1 / GZ=2

const Framing := preload("res://scripts/story_framing.gd")
const Assets := preload("res://scripts/story_assets.gd")

## 非当前角色的压暗系数。1.0 = 不压暗，0 = 全黑。
## ⚠️ 这是 `modulate` **相乘**，不是盖一层半透明黑 —— 只压立绘自己，不连背景一起压。
@export var dim: float = 0.45

## 各段时长（秒）。想调节奏直接改这里，**和 road_test 的导出一致**。
@export var fade_dur: float = 0.7      ## 淡入
@export var slide_dur: float = 0.45    ## 滑入
@export var move_dur: float = 0.45     ## 换槽
@export var shake_dur: float = 0.28    ## 抖一下（一惊）
@export var nudge_dur: float = 0.5     ## 平移一下再回来（浮动 / 点头）
## 背景推近（`@zoom`）。**这个不归 stage 动**（背景在 `story_director` 手里），
## 但默认时长表在这儿 —— 导演的 `_dur()` 只问这一张表，别处不要再抄一份。
@export var zoom_dur: float = 1.0

## 槽位 → z_index。右边的人叠在左边的人上面（road_test 的 YY=1 / GZ=2 就是这个）。
const SLOT_Z := {"left": 1, "center": 2, "right": 3}

## `@shake` **每一摆**相对上一摆还剩多少（阻尼比）。0.55 ≈ 两摆之后剩三成。
## 剧本里写 `decay=` 可以单次覆盖；改这里 = 改所有 `@shake` 的默认手感。
## ⚠️ 它是**按摆**衰减的，不是按「来回一趟」：`cycles=3` 一共 6 摆。
const SHAKE_DECAY := 0.55
## 抖动的**第一摆**幅度（设计像素）。`strength` 乘在它上面。road_test 手调的原值。
const SHAKE_BASE_AMP := 34.0

## 角色码 → Sprite2D
var _sprites: Dictionary = {}
## 角色码 → 当前槽位（`move_to` 和 z_index 要用）
var _slot: Dictionary = {}
## 角色码 → 手工压暗系数（`@dim` 设的）。没设过的走 `dim` 默认值。
var _dim_override: Dictionary = {}
## 缓存一次角色表/表情别名，别每次换表情都读盘
var _expressions: Dictionary = {}
## 当前被高亮的人。`_apply_focus` 记下来，`show_char` 里要参考。
var _focus_code: String = ""


# ===========================================================================
#  查询
# ===========================================================================

func is_on_stage(code: String) -> bool:
	return _sprites.has(code.to_upper())


func sprite_of(code: String) -> Sprite2D:
	return _sprites.get(code.to_upper(), null)


func codes_on_stage() -> Array:
	return _sprites.keys()


func slot_of(code: String) -> String:
	return _slot.get(code.to_upper(), "")


## 给测试/调试看：某人的实际取景（位置、缩放、压暗）。
func snapshot(code: String) -> Dictionary:
	var s: Sprite2D = sprite_of(code)
	if s == null:
		return {}
	return {"position": s.position, "scale": s.scale,
			"modulate": s.modulate, "slot": slot_of(code), "z_index": s.z_index,
			"texture": s.texture}


## 把台上的人打包成**存档能吃的普通数据**（不含 Node 引用）。
##
## 存的是**贴图路径**而不是表情 token —— `@expr ll 0.4` 到底解析成了哪张图，
## 只有 `Assets.expression_version()` 知道；存在档里再解析一遍等于把
## 「表情别名表」的变化也带进老存档（改了 `expressions.txt`，读档的脸就变了）。
## 路径是死的，读回来一定是当初看到的那张。
##
## `dim` 取 `modulate.r`：压暗是 `Color(k,k,k,a)` 相乘，rgb 三通道相同，
## 取一个就够。
func to_dict() -> Array:
	var out: Array = []
	for c: String in _sprites:
		var s: Sprite2D = _sprites[c]
		var path := ""
		if s.texture != null:
			path = s.texture.resource_path
		out.append({
			"code": c,
			"slot": str(_slot.get(c, "center")),
			"path": path,
			"visible": s.visible,
			"alpha": s.modulate.a,
			"dim": s.modulate.r,
			# 显式 `@dim` 的系数（没设过 = -1）。和 `dim` 分开记：`dim` 里
			# 大部分是**自动**压暗出来的 0.45，反推不出「这句我手设过没有」。
			"dim_override": float(_dim_override.get(c, -1.0)),
		})
	return out


## 按 `to_dict()` 的数据重建舞台。
##
## ⚠️ **不认识的立绘要先摘掉**：读档那一刻台上可能已经有人了（比如先跑了
## `_ready()` 里别的逻辑），留着就会出现「存档里没有的人还站在台上」。
## 用 `remove_child` + `queue_free` 而不是只 `queue_free` —— 后者要到帧末才真删，
## 这一帧里同名的 Sprite2D 会撞名被改名。
func restore(rows: Array) -> void:
	var keep: Dictionary = {}
	for row: Dictionary in rows:
		keep[str(row.get("code", "")).to_upper()] = true
	for c: String in _sprites.keys():
		if keep.has(c):
			continue
		var old: Sprite2D = _sprites[c]
		remove_child(old)
		old.queue_free()
		_sprites.erase(c)
		_slot.erase(c)
		_dim_override.erase(c)
	_focus_code = ""

	for row: Dictionary in rows:
		var code: String = str(row.get("code", "")).to_upper()
		if code.is_empty():
			continue
		var s: Sprite2D = _ensure_sprite(code)
		var path: String = str(row.get("path", ""))
		if not path.is_empty() and ResourceLoader.exists(path):
			s.texture = load(path) as Texture2D
		var slot: String = str(row.get("slot", "center"))
		_set_slot(code, slot)
		var f: Dictionary = Framing.frame(code, slot)
		s.position = f.position
		s.scale = Vector2(f.scale, f.scale)
		s.visible = bool(row.get("visible", true))
		var k: float = float(row.get("dim", 1.0))
		s.modulate = Color(k, k, k, float(row.get("alpha", 1.0)))
		# 老存档没有这一栏 → -1 → 当作「没手设过」，行为和以前一致
		var ov: float = float(row.get("dim_override", -1.0))
		if ov >= 0.0 and ov < 1.0:
			_dim_override[code] = ov
		else:
			_dim_override.erase(code)


## 某条指令**没写 `dur=`**（哨兵 `-1`）时该用多长（秒）。
## 认不出的 `op` 返回 `0.0`（= 硬切），不 push_warning —— 这是个查询口，
## 调用方（`story_director._dur()`）只在**真要取时长**时才问它。
##
## 【为什么由这一层回答】默认值只有这里知道，而且是**分支**的：`show_char` 按
## `enter` 分走 `slide_dur` / `fade_dur`。导演那边再推一遍就等于有两个真相，
## 改了一边不会报错、只是手感慢慢跑偏 —— 和 `shake_amps()` 抽出来单测同一个理由。
func default_dur_for(op: String, enter: String = "fade") -> float:
	match op:
		"show":
			return slide_dur if enter == "slide" else fade_dur
		"hide", "clear":
			return slide_dur
		"move":
			return move_dur
		"shake":
			return shake_dur
		"nudge":
			return nudge_dur
		"zoom":
			return zoom_dur
	return 0.0


# ===========================================================================
#  上/下场
# ===========================================================================

## `@show … from=left|right` 的值归一。不认识的返回空串 = 按落点自动判方向。
static func _clean_side(s: String) -> String:
	var v: String = s.strip_edges().to_lower()
	if v == "left" or v == "左":
		return "left"
	if v == "right" or v == "右":
		return "right"
	return ""


## `@show … ease=` 的取值 → `[TRANS, EASE]`。
## 不写 = `TRANS_QUINT / EASE_OUT`（「唰」一下滑进来：起步快、收尾慢）。
## `inout` = **和 `@move` 同一条曲线**（`SINE / EASE_IN_OUT`）——
## 两个人同时位移、又要求「看起来一起走完」时必须选它：时长一样但曲线不一样，
## 快收尾的那个会先「到站」，肉眼上就是没同步。
static func slide_ease(name: String) -> Array:
	match name.strip_edges().to_lower():
		"inout", "sine":
			return [Tween.TRANS_SINE, Tween.EASE_IN_OUT]
		"in":
			return [Tween.TRANS_SINE, Tween.EASE_IN]
		"linear":
			return [Tween.TRANS_LINEAR, Tween.EASE_OUT]
	return [Tween.TRANS_QUINT, Tween.EASE_OUT]


## `@show … focus=none` 的取值：`none` / `off` / `0` / `no` / `不` = **不抢焦点**。
## 用途：几个人一起淡进来时不想出现「谁亮谁暗」—— 都把亮度摆回 1.0 就完事，
## 焦点等下一句台词自己定（`_show_line()` 会对说话人 `focus_on`）。
static func focus_wanted(token: String) -> bool:
	return not (token.strip_edges().to_lower() in ["none", "off", "0", "no", "false", "不"])


## 上立绘。`token` 可以是版本号（`1.0`）或表情别名（`shock`）。
## `enter`：`fade` 原地淡入 / `slide` 从屏幕外滑入 / `none` 直接出现。
## `focus_mode`：`none`（等） = **别抢焦点**，只把这个人自己提亮（见 `focus_wanted`）。
func show_char(code: String, slot: String = "center", token: String = "0.1",
		enter: String = "fade", dur: float = -1.0, from_side: String = "",
		ease_name: String = "", focus_mode: String = "") -> void:
	var c := code.to_upper()
	var s: Sprite2D = _ensure_sprite(c)
	var tex: Texture2D = _texture_for(c, token)
	if tex != null:
		s.texture = tex

	# 上场的取景（同一角色换槽时 y 不变，但统一走 frame 更省心）
	var f: Dictionary = Framing.frame(c, slot)
	var home: Vector2 = f.position
	s.scale = Vector2(f.scale, f.scale)
	_set_slot(c, slot)

	if not s.visible:
		# 新上场：先把明暗摆好。`focus=none` 时**不动别人**，只把这个人自己提亮 ——
		# 几个人一起淡进来时不会出现「最后写的那个亮、先写的那个被压暗」。
		if focus_wanted(focus_mode):
			_apply_focus(c)
		else:
			_set_dim(s, 1.0)
		match enter:
			"slide":
				# ⚠️ 方向按**算出来的横坐标**判，不是按槽名 —— 比例站位（`2/5`）没有槽名，
				# 按槽名判会把左半边的人判成「从右边进来」。
				# `from_side`（剧本里的 `from=left|right`）可以显式指定：
				# 「人从右边进来、但最后停在屏幕正中」时自动判会判成从左边进。
				var side: String = _clean_side(from_side)
				if side.is_empty():
					side = Framing.entry_side_for_x(f.slot_x)
				s.position = Vector2(Framing.offstage_x(c, side), home.y)
				s.visible = true
				var e: Array = slide_ease(ease_name)
				await _tween_prop(s, "position", home, _use(dur, slide_dur), e[0], e[1])
				return
			"none":
				s.position = home
				s.visible = true
				return
			_:
				s.position = home
				s.modulate.a = 0.0
				s.visible = true
				await _tween_prop(s, "modulate:a", 1.0, _use(dur, fade_dur))
				return

	# 已经在台上：只换槽/换图，不动 alpha
	s.position = home


## 退场。`fade` = 淡出后隐藏。
func hide_char(code: String, dur: float = -1.0) -> void:
	var c := code.to_upper()
	var s: Sprite2D = sprite_of(c)
	if s == null:
		return
	await _tween_prop(s, "modulate:a", 0.0, _use(dur, slide_dur))
	s.visible = false
	# 退场后仍留在 _sprites 里（下次 show 复用），但把 alpha 复位，
	# 否则下次"已经在台上"那条分支会以为它可见却全透明。
	s.modulate.a = 1.0


## 所有人退场。
func clear(dur: float = -1.0) -> void:
	var names: Array = _sprites.keys()
	if names.is_empty():
		return
	# ⚠️ **tween 要懒建，而且一个可见的人都没有时一个都不建。**
	# `create_tween()` 之后一个 tweener 都没加上去的话，Godot 直接报
	# 「Tween (bound to /root/Story/Stage): started with no Tweeners.」。
	# 这个条件很容易撞上：连着两次 `@bg none` —— 第一次已经把人淡掉了，
	# 第二次台上一个人都没有。表现无害（本来就没东西要淡），但日志会脏。
	var tw: Tween = null
	for c: String in names:
		var s: Sprite2D = _sprites[c]
		if not s.visible:
			continue
		if tw == null:
			tw = create_tween()
			tw.set_parallel(true)
		tw.tween_property(s, "modulate:a", 0.0, _use(dur, slide_dur))
	if tw != null:
		await tw.finished
	for c: String in names:
		var s: Sprite2D = _sprites[c]
		s.visible = false
		s.modulate.a = 1.0


# ===========================================================================
#  表情 / 走位 / 高亮
# ===========================================================================

## 原地换表情（别名或版本号）。位置、缩放、压暗**一律不动** —— 这就是
## `align_portraits.py` 把差分对齐到同一内容框的意义所在。
## 返回是否换成功（缺图时降级到基准立绘并返回 false）。
func set_expr(code: String, token: String) -> bool:
	var c := code.to_upper()
	var s: Sprite2D = sprite_of(c)
	if s == null:
		push_warning("演出：`@expr %s` 但 %s 不在台上" % [code, c])
		return false
	var tex: Texture2D = _texture_for(c, token)
	if tex == null:
		return false
	var ok: bool = tex != _base_texture(c)
	s.texture = tex
	return ok


## 移到另一个槽。
func move_to(code: String, slot: String, dur: float = -1.0) -> void:
	var c := code.to_upper()
	var s: Sprite2D = sprite_of(c)
	if s == null:
		push_warning("演出：`@move %s` 但 %s 不在台上" % [code, c])
		return
	var f: Dictionary = Framing.frame(c, slot)
	_set_slot(c, slot)
	await _tween_prop(s, "position", f.position, _use(dur, move_dur),
			Tween.TRANS_SINE, Tween.EASE_IN_OUT)


## 高亮某人、压暗其余。**说话时由导演自动调用**，剧本一般不用手写 `@focus`。
func focus_on(code: String) -> void:
	_apply_focus(code.to_upper())


## 手工设某人的压暗系数。节目里 `@dim gz 0.8`。系数 1.0 = 恢复。
##
## ⚠️ **1.0 是把覆盖那条整个摘掉**，不是存一个 1.0：留着覆盖的话，这个人以后
## 说话/别人说话都不会再被自动压暗（`_apply_focus()` 让显式覆盖压过自动明暗）。
## 2026-11-12 踩过：躲着说的那段结束时 `@dim ey 1.0` 复位，结果硬切换组回鸽子组，
## 鸽子说话时二严还是全亮的 —— 看着像「focus 没给到说话的人」。
func set_dim(code: String, k: float) -> void:
	var c := code.to_upper()
	var v: float = clampf(k, 0.0, 1.0)
	if v >= 1.0:
		_dim_override.erase(c)
	else:
		_dim_override[c] = v
	var s: Sprite2D = sprite_of(c)
	if s != null:
		_set_dim(s, v)


## 抖动的**幅度序列**（都是正数，方向由调用方逐摆交替给）：
## 共 `2 × cycles` 摆，第 k 摆 = 第一摆 × `decay`^k。
##
## 抽成静态纯函数**只是为了能单测** —— 「抖三下」写成两下、衰减比写反成越抖越大，
## 这类错光看动画只会觉得「有点怪」，不会想到是序列本身算错了。
## `decay <= 0` 时退回 `SHAKE_DECAY`（导演在不写 `decay=` 时传的就是 -1）。
static func shake_amps(strength: float, cycles: int, decay: float) -> Array[float]:
	var d: float = decay if decay > 0.0 else SHAKE_DECAY
	var out: Array[float] = []
	var a: float = SHAKE_BASE_AMP * strength
	for k in range(2 * maxi(cycles, 1)):
		out.append(a)
		a *= d
	return out


## 抖一下 —— 一惊的那一下。`target` 传角色码，或 `screen` 抖整屏。
## `strength` 是幅度倍数（1.0 = 第一摆 34px）。
## `axis` 抖哪个方向：`y`（默认，上下）/ `x`（左右）。
## `cycles` 来回几趟（1 = 抖一下；「左右循环三次、幅度越来越小」就写 3）。
## `decay` 每一摆相对上一摆剩多少，不给就用 `SHAKE_DECAY`。
##
## 【形状】`−A, +A·d, −A·d², +A·d³ …` 逐摆交替、**幅度几何衰减**，最后一段回原位；
## 每段**等长**（周期恒定、只有幅度在缩，这才是阻尼振荡的样子；每段单独配时长
## 会让频率也跟着变，看着像卡顿）。
## ⚠️ `cycles=1` 就是 `−A, +A·d, 回原位`。旧版是写死的 `−34, +14, 回位`
## （相当于 `d=0.41`）—— 现在默认 `d=0.55`，所以**老的 `@shake` 回弹会略大一点**。
##
## ⚠️ `axis` 只决定 tween 的属性路径（`position:x` / `position:y`），
## 幅度和节奏**两个轴共用** —— 换轴不换手感。
func shake(target: String, strength: float = 1.0, dur: float = -1.0, axis: String = "y",
		cycles: int = 1, decay: float = -1.0) -> void:
	var t: float = _use(dur, shake_dur)
	var node: Node2D = null
	var home: Vector2 = Vector2.ZERO
	if target.to_lower() == "screen":
		node = self
		home = position
	else:
		node = sprite_of(target)
		if node == null:
			push_warning("演出：`@shake %s` 但 %s 不在台上" % [target, target.to_upper()])
			return
		home = node.position

	# 第 0 摆朝**负**方向（对 y 是「先上」、对 x 是「先左」），之后逐摆换向 ——
	# 同一条式子管两个轴，符号不用分两套。
	var prop: String = "position:x" if axis.strip_edges().to_lower() == "x" else "position:y"
	var base: float = home.x if prop == "position:x" else home.y
	# 幅度序列交给 `shake_amps()`（纯函数、可单测），这里只管怎么摆。
	var amps: Array[float] = shake_amps(strength, cycles, decay)
	# 段数 = 摆数 + 1 段收尾，**每段等长**。
	var seg: float = t / float(amps.size() + 1)
	var tw: Tween = create_tween()
	for k in amps.size():
		var dir: float = -1.0 if k % 2 == 0 else 1.0
		tw.tween_property(node, prop, base + dir * amps[k], seg)
	# 收尾**显式拉回原位**：阻尼振荡的最后一段本来就停在小偏移上，不算这一段
	# 就会以「差几个像素」收场，站位会一点点飘走。
	tw.tween_property(node, prop, base, seg)
	await tw.finished


## 平滑地位移一下**再回到原位** —— 浮动 / 点头那种慢动作，不是 `shake()` 的一惊。
## 相对现在的站位偏移 `(dx, dy)` 像素，去程 `t*0.45`、回程 `t*0.55`。
##
## 【和 `shake()` 的分工】别混用：
##   `shake` = 快抖（默认 0.28s，幅度固定、逐摆衰减，`cycles` 摆）
##   `nudge` = 慢挪（默认 0.5s，幅度 `dx`/`dy` 自己给，走一个来回）
func nudge(code: String, dx: float = 0.0, dy: float = 0.0, dur: float = -1.0) -> void:
	var s: Sprite2D = sprite_of(code)
	if s == null:
		push_warning("演出：`@nudge %s` 但 %s 不在台上" % [code, code.to_upper()])
		return
	var home: Vector2 = s.position
	var t: float = _use(dur, nudge_dur)
	var tw: Tween = create_tween()
	tw.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(s, "position", home + Vector2(dx, dy), t * 0.45)
	tw.tween_property(s, "position", home, t * 0.55)
	await tw.finished


# ===========================================================================
#  内部
# ===========================================================================

## 按角色码建（或复用）Sprite2D。**三样必须显式设**，见文件头注释。
func _ensure_sprite(code: String) -> Sprite2D:
	if _sprites.has(code):
		return _sprites[code]
	var s := Sprite2D.new()
	s.name = code
	s.centered = false                                  # ⚠️ 否则 framing 全错
	s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR  # ⚠️ 项目默认 Nearest
	s.z_index = SLOT_Z.get("center", 2)
	s.visible = false
	add_child(s)
	_sprites[code] = s
	return s


## 记站位 + 定层级。命名槽查 `SLOT_Z`，**比例写法**按横坐标定。
##
## ⚠️ 比例 token **原样存进 `_slot`**（存 `"2/5"`，不归一成 `"left"`）——
## 之后 `move_to` / `slot_of()` 还要靠它算 x，归一了就等于把 `2/5` 当成 `1/3`。
func _set_slot(code: String, slot: String) -> void:
	var key: String = Assets.slot_of(slot)
	if key == "":
		if Assets.position_fraction(slot) < 0.0:
			push_warning("演出：认不出的站位 `%s`，按中间处理" % slot)
			key = "center"
		else:
			key = slot.strip_edges()
	_slot[code] = key
	var s: Sprite2D = _sprites.get(code)
	if s != null:
		s.z_index = _z_for(key)


## 站位 token → z_index。命名槽查表；比例写法按**横坐标**定。
## 这条式子对三个命名槽给出**逐项相同**的结果（426.7→1、640→2、853.3→3），
## 所以比例不是新规则，只是把「越靠右越靠前」推广到任意刻度。
func _z_for(key: String) -> int:
	var named: Variant = SLOT_Z.get(key)
	if named != null:
		return int(named)
	var x: float = Framing.slot_x(key)
	if is_equal_approx(x, Framing.DESIGN_W * 0.5):
		return 2
	return 1 if x < Framing.DESIGN_W * 0.5 else 3


## 角色码 + 版本号/别名 → 纹理。走 `story_assets.gd` 的三层降级：
## 别名 → 文件（含 `-rm` 可缺省）→ 缺图退回基准立绘并 warning。**不返回 null 崩溃**。
func _texture_for(code: String, token: String) -> Texture2D:
	if _expressions.is_empty():
		_expressions = Assets.load_expressions()
	var ver: String = Assets.expression_version(code, token, _expressions)
	if ver == "":
		push_warning("演出：%s 没有表情 `%s`，退回基准立绘" % [code, token])
		ver = "0.1"
	var path: String = Assets.portrait_path(code, ver)
	if path.is_empty():
		push_warning("演出：%s 的立绘 %s 找不到，退回基准立绘" % [code, ver])
		path = Assets.portrait_path(code, "0.1")
	if path.is_empty():
		push_warning("演出：%s 连基准立绘都没有，这一条跳过" % code)
		return null
	if not ResourceLoader.exists(path):
		push_warning("演出：%s 文件不在（%s）" % [code, path])
		return null
	return load(path) as Texture2D


func _base_texture(code: String) -> Texture2D:
	var p: String = Assets.portrait_path(code, "0.1")
	if p.is_empty() or not ResourceLoader.exists(p):
		return null
	return load(p) as Texture2D


func _is_focus(code: String) -> bool:
	return code == _focus_code


## 把「除了 actor 之外的人」压暗。**只写 rgb、保留 alpha**。
##
## `actor` 可以是一个代码，也可以是 `&` 连起来的**组合说话人**
## （`GZ&EY = 鸽子&二严`）：组合里的每个人都保持常亮，其余照常压暗。
## 这是「两个人一起说同一句」用的 —— 没有这一条的话，组合码在台上找不到
## 对应立绘，`_apply_focus` 会把**所有人**一起压暗，那句「？？？」就是黑着脸说的。
##
## ⚠️ **显式 `@dim` 过的角色，说话时也不会自动提亮**（2026-11-12 用户要的效果：
## 两个人躲在暗处说话，谁开口都还是暗的）。想恢复正常高亮就 `@dim <角色> 1.0`。
## 没 `@dim` 过的人照旧：说话提到 1.0、其余压到默认 `dim`。
func _apply_focus(actor: String) -> void:
	_focus_code = actor
	var keep: Dictionary = {}
	for c: String in focus_codes(actor):
		keep[c] = true
	for c: String in _sprites:
		var s: Sprite2D = _sprites[c]
		if keep.has(c):
			_set_dim(s, float(_dim_override.get(c, 1.0)))
		else:
			_set_dim(s, _dim_for(c))


## `actor` → 要保持常亮的代码列表。单人就一个；组合说话人（`GZ&EY`）拆成多个。
## 单独抽出来是为了能单测 —— 拆错的后果是「组合那句全员变暗」，画面上只像没生效。
static func focus_codes(actor: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for c in actor.split("&", false):
		var k: String = c.strip_edges().to_upper()
		if not k.is_empty() and not out.has(k):
			out.append(k)
	return out


func _dim_for(code: String) -> float:
	return float(_dim_override.get(code, dim))


## ⚠️ 只写 rgb、保留 alpha —— alpha 那边可能正被淡入的 tween 占着，整条
## modulate 重写会打架。
func _set_dim(s: Sprite2D, k: float) -> void:
	s.modulate = Color(k, k, k, s.modulate.a)


func _use(dur: float, fallback: float) -> float:
	return fallback if dur < 0.0 else dur


func _tween_prop(node: Object, prop: String, to: Variant, dur: float,
		trans: int = Tween.TRANS_SINE, easing: int = Tween.EASE_OUT) -> void:
	var tw: Tween = create_tween()
	tw.tween_property(node, prop, to, dur).set_trans(trans).set_ease(easing)
	await tw.finished
