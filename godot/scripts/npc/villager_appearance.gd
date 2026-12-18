extends RefCounted
## Authored looks keyed by identity. Colors and modules are independent.

const LOOKS := {
	"vlg_1": {},
	"vlg_2": {"hair_style": "short", "skin": "#d3a16f", "hair": "#5d432f", "tunic": "#4f7289", "cloth": "#b9b6a0", "strap": true, "collar": "open", "build": 1.06},
	"vlg_3": {"hair_style": "bun", "skin": "#aa765e", "hair": "#34232b", "tunic": "#78618c", "cloth": "#d4a6a7", "collar": "high", "build": 0.97},
	"vlg_4": {"hair_style": "long", "skin": "#b97e5f", "hair": "#25282c", "tunic": "#367870", "cloth": "#b0c0a0", "strap": true, "height": 1.035, "collar": "high"},
	"vlg_5": {"hair_style": "swept", "skin": "#c69572", "hair": "#594234", "tunic": "#745945", "cloth": "#c5aa7d", "facial_hair": "full", "build": 1.13, "brow_angle": 0.0, "cuff_depth": 0.095, "buckle_width": 0.105, "height": 1.035, "leather": "#49372e"},
	"vlg_6": {"hair_style": "tied", "skin": "#e8b695", "hair": "#9b4c32", "tunic": "#566e42", "cloth": "#d7bf82", "build": 0.94, "bare_hands": true, "boot_cuff": 0.035, "collar": "open", "metal": "#c7a052"},
	"vlg_7": {"hair_style": "parted", "skin": "#9e6956", "hair": "#312737", "tunic": "#624d77", "cloth": "#db9a69", "pants": "#414255", "height": 0.965, "brow_angle": 0.2, "cuff_depth": 0.05, "strap": true},
	"vlg_8": {"hair_style": "short", "skin": "#dcb28c", "hair": "#ba8b50", "tunic": "#a47940", "cloth": "#a0a471", "facial_hair": "mustache", "collar": "open", "build": 1.05},
}

static func get_look(id: String, saved_colors: Dictionary) -> Dictionary:
	if LOOKS.has(id):
		return LOOKS[id]
	var colors := NpcDefinition.sanitize_appearance(saved_colors)
	return {"hair_style": "short", "skin": colors.skin, "hair": colors.hair,
		"tunic": colors.shirt, "pants": colors.pants, "leather": colors.shoes}
