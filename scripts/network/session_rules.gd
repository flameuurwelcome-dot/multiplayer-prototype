extends RefCounted

const MAPS := {"range": "Test Range", "market": "Wide Awake Market", "studio": "Soundstage Studio",
	"garage": "Parking Garage", "flat": "Flat Test Map", "mega": "Mega Map"}
const INDOOR_MAPS := ["studio", "garage"]
const TOGGLES := {
	"guest_spawn": "Guests can spawn props",
	"guest_clear": "Guests can clear all props",
	"vclip": "Allow VClip",
	"starter_props": "Place starter car and donut",
	"cycle": "Advance time",
	"cheats": "Enable host cheats",
	"impact_damage": "Moving props can injure players and bots",
	"pvp": "Guns can damage other players",
}
const DEFAULTS := {
	"map": "range", "hour": 14.0, "guest_spawn": true, "guest_clear": true,
	"vclip": true, "starter_props": true, "cycle": false, "cheats": false, "impact_damage": true, "pvp": true,
}


static func validate(value: Variant) -> Dictionary:
	if not value is Dictionary or not value.get("map") is String or not MAPS.has(value.map):
		return {}
	var hour = value.get("hour")
	if not (hour is float or hour is int) or not is_finite(hour) or hour < 0.0 or hour >= 24.0:
		return {}
	var rules := {"map": value.map, "hour": float(hour)}
	for key: String in TOGGLES:
		if not value.get(key) is bool:
			return {}
		rules[key] = value[key]
	# The seed a map built from code is made with (the Mega Map). The host sends its own.
	var map_seed = value.get("seed")
	if (map_seed is float or map_seed is int) and is_finite(map_seed):
		rules.seed = int(map_seed)
	return rules


static func format_hour(value: float) -> String:
	var minutes := posmod(roundi(value * 60.0), 24 * 60)
	@warning_ignore("integer_division")
	return "%02d:%02d" % [minutes / 60, minutes % 60]
