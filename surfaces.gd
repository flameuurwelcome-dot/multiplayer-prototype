extends RefCounted

## What the ground under a tyre is made of, and how a tyre behaves on it.
## grip: static friction, as a share of dry asphalt's. slide: the friction of rubber that
## slides fast over it, as a share of its static friction. stribeck: the sliding speed (m/s)
## over which the one falls to the other. roll: rolling resistance (force per load).
## loose: 0 for a hard surface, 1 for one the tyre digs into, where the most hold comes at
## more wheelspin and a sliding tyre keeps nearly all of it (a spinning wheel on gravel or
## snow still pushes). sound: which rolling noise plays. dust: colour of what the tyres throw up.

enum { ASPHALT, CONCRETE, SMOOTH, METAL, WOOD, GRASS, DIRT, ROCK, SNOW, PACKED_SNOW, ICE, SAND, PROP }

const TYPES := [
	{"name": "asphalt", "grip": 1.0, "slide": 0.84, "stribeck": 6.0, "roll": 0.013, "loose": 0.0, "sound": "road", "dust": Color(0.86, 0.86, 0.86, 0.5)},
	{"name": "concrete", "grip": 0.96, "slide": 0.84, "stribeck": 6.0, "roll": 0.013, "loose": 0.0, "sound": "road", "dust": Color(0.86, 0.86, 0.86, 0.5)},
	{"name": "smooth floor", "grip": 0.86, "slide": 0.75, "stribeck": 5.0, "roll": 0.011, "loose": 0.0, "sound": "road", "dust": Color(0.86, 0.86, 0.86, 0.5)},
	{"name": "metal", "grip": 0.7, "slide": 0.7, "stribeck": 4.0, "roll": 0.011, "loose": 0.0, "sound": "road", "dust": Color(0.86, 0.86, 0.86, 0.4)},
	{"name": "wood", "grip": 0.8, "slide": 0.75, "stribeck": 5.0, "roll": 0.016, "loose": 0.0, "sound": "road", "dust": Color(0.86, 0.86, 0.86, 0.4)},
	{"name": "grass", "grip": 0.58, "slide": 0.9, "stribeck": 5.0, "roll": 0.06, "loose": 0.7, "sound": "dirt", "dust": Color(0.42, 0.36, 0.24, 0.45)},
	{"name": "dirt", "grip": 0.66, "slide": 0.95, "stribeck": 5.0, "roll": 0.045, "loose": 1.0, "sound": "dirt", "dust": Color(0.52, 0.42, 0.3, 0.55)},
	{"name": "rock", "grip": 0.82, "slide": 0.82, "stribeck": 6.0, "roll": 0.025, "loose": 0.2, "sound": "dirt", "dust": Color(0.6, 0.58, 0.55, 0.45)},
	{"name": "snow", "grip": 0.48, "slide": 0.92, "stribeck": 4.0, "roll": 0.035, "loose": 1.0, "sound": "snow", "dust": Color(0.96, 0.97, 1.0, 0.6)},
	{"name": "packed snow", "grip": 0.55, "slide": 0.85, "stribeck": 4.0, "roll": 0.022, "loose": 0.7, "sound": "snow", "dust": Color(0.93, 0.94, 0.97, 0.55)},
	{"name": "ice", "grip": 0.13, "slide": 0.6, "stribeck": 2.0, "roll": 0.009, "loose": 0.0, "sound": "snow", "dust": Color(0.9, 0.95, 1.0, 0.3)},
	{"name": "sand", "grip": 0.5, "slide": 0.97, "stribeck": 5.0, "roll": 0.14, "loose": 1.0, "sound": "dirt", "dust": Color(0.78, 0.7, 0.5, 0.55)},
	{"name": "prop", "grip": 0.8, "slide": 0.78, "stribeck": 5.0, "roll": 0.02, "loose": 0.0, "sound": "road", "dust": Color(0.86, 0.86, 0.86, 0.4)},
]
# Terrain3D paint layers of the Range, in the order of its texture list.
const TERRAIN := [GRASS, DIRT, ROCK, SNOW]
const TERRAIN_WINTER := [SNOW, PACKED_SNOW, ROCK, SNOW]
# Words in the name of a solid object (or of what it belongs to) that say what it is made of.
const WORDS := {
	"asphalt": ASPHALT, "road": ASPHALT, "tarmac": ASPHALT, "ice": ICE, "snow": SNOW, "sand": SAND,
	"grass": GRASS, "dirt": DIRT, "gravel": DIRT, "mud": DIRT, "wood": WOOD, "plank": WOOD,
	"metal": METAL, "steel": METAL, "court": SMOOTH, "tile": SMOOTH, "tiles": SMOOTH, "parking": SMOOTH,
}

static var _known := {} # instance ID of a solid object -> its surface


static func grip(surface: int) -> float:
	return TYPES[surface].grip


# The surface a ray hit: `collider` is what it hit and `at` is where.
static func of(collider: Object, at: Vector3) -> int:
	if collider == null:
		return CONCRETE
	if collider is RigidBody3D:
		return PROP
	var id := collider.get_instance_id()
	var known: int = _known.get(id, -1)
	if known >= 0:
		return known
	if collider.is_class("Terrain3D"):
		# The paint under the tyre. Not remembered: it changes from place to place.
		var data: Object = collider.get("data")
		if data == null:
			return GRASS
		var paint: Vector3 = data.call("get_texture_id", at)
		var layer := int(paint.y if paint.z > 0.5 else paint.x)
		var layers: Array = TERRAIN_WINTER if collider.get_meta(&"winter", false) else TERRAIN
		return layers[layer] if layer >= 0 and layer < layers.size() else GRASS
	var found := CONCRETE
	var node := collider as Node
	if node:
		if node.has_meta(&"surface"):
			found = int(node.get_meta(&"surface"))
		else:
			found = _from_name(node)
	if _known.size() > 4096:
		_known.clear()
	_known[id] = found
	return found


static func _from_name(node: Node) -> int:
	var parent := node.get_parent()
	# Whole words only: "SiteOffice" is not made of ice.
	for word in (str(node.name) + " " + (str(parent.name) if parent else "")).capitalize().to_lower().split(" ", false):
		if WORDS.has(word):
			return WORDS[word]
	return CONCRETE
