class_name TorchWorldModel
extends Node3D
## Compact placed torch using the shared low-poly torch mesh and flame treatment.

const ToolModelScript := preload("res://scripts/player/tool_model.gd")
var flame: MeshInstance3D
var _phase := 0.0

func setup(lit: bool, facing: int) -> void:
	name = "PlacedTorchModel"
	rotation.y = posmod(facing, 4) * PI * 0.5
	var torch := MeshInstance3D.new()
	torch.mesh = ToolModelScript._torch_mesh(lit)
	torch.position = Vector3(0.5, 0.20, 0.5)
	torch.scale = Vector3(0.92, 0.92, 0.92)
	var wood := StandardMaterial3D.new()
	wood.vertex_color_use_as_albedo = true
	wood.roughness = 1.0
	torch.material_override = wood
	torch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(torch)
	flame = MeshInstance3D.new()
	flame.name = "Flame"
	var shape := PrismMesh.new()
	shape.size = Vector3(0.15, 0.21, 0.15)
	flame.mesh = shape
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color("#ffb13f")
	material.emission_enabled = true
	material.emission = Color("#ff7a28")
	material.emission_energy_multiplier = 1.0
	flame.material_override = material
	# Bring the flame base into the wrapped head and slightly toward the
	# torch's facing side, so the emissive prism reads as attached rather than
	# floating behind the wood from a low first-person camera angle.
	flame.position = Vector3(0.5, 0.64, 0.43)
	flame.visible = lit
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(flame)

func set_lit(value: bool) -> void:
	if flame != null:
		flame.visible = value

func _process(delta: float) -> void:
	if flame == null or not flame.visible:
		return
	_phase += delta
	flame.scale.y = 0.9 + 0.12 * sin(_phase * 11.0)
