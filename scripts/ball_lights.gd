extends Node3D
## 给场上每颗发光大理石球点一盏**小 OmniLight3D**，让球的光能倒映在水面上。
##
## 【为什么要另加灯】球本身的「发光」来自 glb 材质里的 Emission —— 它只是
## **自己亮**，不会照亮任何东西，所以水面完全收不到。水面的低粗糙度
## （`water.gdshader` 的 `water_roughness=0.04`）+ 点光的高光，才会出现
## 那条朝摄像机拉过来的倒影。用户 2026-11-24：「不用太强」→ 默认 `light_energy=0.22`。
##
## ⚠️ 灯放在球的**上方**（`y≈0.7`，出水）而不是球心（`y=0`，正好贴水面）：
## 贴水面高光角度不对，还容易闪。灯**不开阴影** —— 只有水面需要它，开阴影纯浪费。
##
## 灯的数量 = 场上 `MarbleBall*` 节点的数量，不手写。以后加球不用回来补节点。

## 每盏灯的强度。这是「不要太强」的主旋钮。
@export var light_energy: float = 0.22
## 衰减半径（米）。远处球的光只在自己附近的水面有倒影。
@export var light_range: float = 12.0
## 灯的本地高度（相对球心，球心 y=0 是水面）。
@export var light_height: float = 0.7
@export var light_color: Color = Color(1.0, 1.0, 1.0)
## 摄像机离灯多远开始**按距离变暗**（米）。近处的倒影保持原样。
@export var fade_begin: float = 25.0
## 从 `fade_begin` 再走多远**完全看不见**（米）。所以 25 + 45 = 70m 处没有倒影。
@export var fade_length: float = 45.0


func _ready() -> void:
	var root: Node = get_parent()
	if root == null:
		return
	for ball: Node in root.get_children():
		if not str(ball.name).begins_with("MarbleBall"):
			continue
		# 重复挂载（脚本重跑 / 场景里已经手加了灯）时不叠第二盏。
		if ball.get_node_or_null("GlowLight") != null:
			continue
		var light := OmniLight3D.new()
		light.name = "GlowLight"
		light.position = Vector3(0.0, light_height, 0.0)
		light.omni_range = light_range
		light.light_energy = light_energy
		light.light_color = light_color
		light.shadow_enabled = false
		# 倒影随「摄像机到球的远近」减弱：近处不变，25m 起线性变暗，70m 完全消失。
		# 用的是 Light3D 自带 distance fade（按摄像机距离算），不用每帧自己调能量。
		light.distance_fade_enabled = true
		light.distance_fade_begin = fade_begin
		light.distance_fade_length = fade_length
		ball.add_child(light)
