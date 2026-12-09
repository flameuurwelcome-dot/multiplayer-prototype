extends RefCounted

const Guns := preload("res://scripts/items/guns.gd")

## The things you can carry in your hotbar, and the pickups that lie around the world.
## A pickup is a small physics prop (props.gd kind "pickup_<item id>"): you can knock it
## around like any other prop, and press E on it to put the item in your hotbar.
## G drops the item you're holding back into the world as a pickup.
##
## The Multi-Tool ("tool") is one item with several modes (Ctrl + scroll). Everywhere
## else in the game the mode's id ("gravity", "launcher", ...) says what is in your hands.

# id -> display name, hotbar slot (0 = key 1), color of the pickup
const TOOLS := {
	"hands": {"name": "Hands", "slot": 0, "color": Color(0.8, 0.8, 0.8)},
	"tool": {"name": "Multi-Tool", "slot": 1, "color": Color(1.0, 0.55, 0.15)},
	"pistol": {"name": "Pistol", "slot": 2, "color": Color("#c9ccd1")},
	"shotgun": {"name": "Shotgun", "slot": 3, "color": Color("#b88452")},
	"rifle": {"name": "Rifle", "slot": 4, "color": Color("#9aa19a")},
	"sniper": {"name": "Sniper", "slot": 5, "color": Color("#c2b280")},
	"admin": {"name": "Admin Gun", "slot": 6, "color": Color("#e02a2a")},
}
# The Multi-Tool's modes, in menu order: name, glow color, what the buttons do.
const MODES := {
	"gravity": {"name": "Gravity Gun", "color": Color(1.0, 0.55, 0.15), "hint": "Hold click: drag"},
	"launcher": {"name": "Launcher", "color": Color(0.2, 0.6, 1.0), "hint": "Click: launch"},
	"remover": {"name": "Remover", "color": Color(0.95, 0.25, 0.25), "hint": "Click: delete"},
	"resizer": {"name": "Cube Resizer", "color": Color(0.20, 0.90, 0.72), "hint": "Drag a cube face"},
	"welder": {"name": "Welder", "color": Color(0.98, 0.8, 0.28), "hint": "Click two props"},
}
const MODE_IDS := ["gravity", "launcher", "remover", "resizer", "welder"]
const DROPPABLE := ["tool"] # Hands can't be dropped
const LOADOUT := ["hands", "tool", "pistol", "shotgun", "rifle", "sniper"]
const PICKUP_PREFIX := "pickup_"


# The hotbar item behind what is in someone's hands (a tool mode belongs to the Multi-Tool).
static func item_of(id: String) -> String:
	return "tool" if MODES.has(id) else id


static func pickup_kinds() -> Array:
	return (DROPPABLE + Guns.IDS).map(func(id: String) -> String: return PICKUP_PREFIX + id)


static func tool_of_pickup(kind: String) -> String:
	return kind.trim_prefix(PICKUP_PREFIX) if kind.begins_with(PICKUP_PREFIX) else ""
