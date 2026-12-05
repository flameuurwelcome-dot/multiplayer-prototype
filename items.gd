extends RefCounted

const Guns := preload("res://guns.gd")

## The tools you can carry in your hotbar, and the pickups that lie around the world.
## A pickup is a small physics prop (props.gd kind "pickup_<tool id>"): you can knock it
## around like any other prop, and press E on it to put the tool in your hotbar.
## G drops the tool you're holding back into the world as a pickup.

# id -> display name, hotbar slot (0 = key 1), color of the pickup
const TOOLS := {
	"hands": {"name": "Hands", "slot": 0, "color": Color(0.8, 0.8, 0.8)},
	"gravity": {"name": "Gravity Gun", "slot": 1, "color": Color(1.0, 0.55, 0.15)},
	"launcher": {"name": "Launcher", "slot": 2, "color": Color(0.2, 0.6, 1.0)},
	"resizer": {"name": "Cube Resizer", "slot": 4, "color": Color(0.20, 0.90, 0.72)},
	"remover": {"name": "Remover", "slot": 3, "color": Color(0.95, 0.25, 0.25)},
	"welder": {"name": "Welder", "slot": 5, "color": Color(0.98, 0.8, 0.28)},
	"pistol": {"name": "Pistol", "slot": 6, "color": Color("#c9ccd1")},
	"shotgun": {"name": "Shotgun", "slot": 7, "color": Color("#b88452")},
	"rifle": {"name": "Rifle", "slot": 8, "color": Color("#9aa19a")},
}
const DROPPABLE := ["gravity", "launcher", "remover", "resizer", "welder"] # Hands can't be dropped
const LOADOUT := ["hands"] + DROPPABLE + Guns.IDS
const PICKUP_PREFIX := "pickup_"


static func pickup_kinds() -> Array:
	return (DROPPABLE + Guns.IDS).map(func(id: String) -> String: return PICKUP_PREFIX + id)


static func tool_of_pickup(kind: String) -> String:
	return kind.trim_prefix(PICKUP_PREFIX) if kind.begins_with(PICKUP_PREFIX) else ""
