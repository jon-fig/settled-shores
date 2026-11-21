extends Node3D
## Both owners supply their own box factory so world and overlay depth stay independent.
var head: MeshInstance3D
var tip: MeshInstance3D
var edge: MeshInstance3D

func build(make_box: Callable) -> void:
	make_box.call(Vector3(0.055, 0.53, 0.055), Vector3(0,0.14,0), Color(0.39,0.25,0.14), self)
	head = make_box.call(Vector3.ONE, Vector3(0,0.37,0), Color.WHITE, self)
	tip = make_box.call(Vector3(0.11,0.055,0.07), Vector3(0.18,0.34,0), Color(0.44,0.32,0.22), self)
	tip.rotation.z = -0.52
	edge = make_box.call(Vector3.ONE, Vector3.ZERO, Color.WHITE, self)

func equip(id: String) -> void:
	visible = id != ""
	if id == "":
		return
	var pick: bool = Items.DEFINITIONS[id].kind == "pickaxe"
	var color := Color(0.49,0.54,0.56) if id.begins_with("stone_") else Color(0.67,0.47,0.28)
	tip.visible = pick
	_tint(head, color)
	_tint(tip, color)
	_tint(edge, color.lightened(0.20))
	head.scale = Vector3(0.32,0.07,0.08) if pick else Vector3(0.16,0.13,0.08)
	edge.scale = Vector3(0.10,0.055,0.065) if pick else Vector3(0.10,0.21,0.065)
	edge.position = Vector3(-0.19,0.345,0) if pick else Vector3(-0.095,0.35,0)
	edge.rotation.z = 0.45 if pick else -0.23

func _tint(part: MeshInstance3D, color: Color) -> void:
	var material := part.material_override
	if material is ShaderMaterial:
		material.set_shader_parameter("tint", color)
	else:
		(material as StandardMaterial3D).albedo_color = color
