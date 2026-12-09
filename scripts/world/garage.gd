extends "res://scripts/world/baked_fixture_shadows.gd"

const DECKS := 5
const RISE := 4.25
const HALF_X := 67.0
const WELL_END := 24.0
const RAMP_X := 5.30
const Sfx := preload("res://scripts/audio/sfx.gd")

@onready var player_spawn: Marker3D = $PlayerSpawn
@onready var starter_props: Marker3D = $StarterProps


func _ready() -> void:
	super._ready()
	Sfx.set_garage_reverb(true)


func _exit_tree() -> void:
	Sfx.set_garage_reverb(false)
	super._exit_tree()
