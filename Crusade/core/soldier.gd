class_name Soldier
extends RefCounted
## One person on the battlefield: worker, soldier, rider, crew or civilian.
## Plain data. The sim writes kinematics/state, the crowd renderer reads the
## render block every frame, economy/avatar/fx read and annotate.
## Contract: see ARCHITECTURE.md §Soldier. Do not rename fields.

enum State { IDLE, MOVE, FIGHT, SHOOT, WORK, ROUT, DEAD, CREW, GARRISON }

## Gore bits (Soldier.gore). Renderer hides the severed part; fx spawns the gib.
const GORE_HEAD := 1
const GORE_ARM_R := 2
const GORE_ARM_L := 4

# --- identity ---------------------------------------------------------------
var uid: int = -1               ## unique, never reused
var idx: int = -1               ## index in Game.sim.soldiers (sim-owned, may change on compaction)
var type: StringName            ## key in Defs.UNITS
var faction: int = 0            ## index in Game.factions; -1 = neutral civilian
var regiment: Regiment          ## null for workers/civilians
var role: StringName = &"infantry"  ## &"worker" &"infantry" &"ranged" &"cavalry" &"siege" &"support" &"hero" &"civilian"
var model: StringName = &"Knight"   ## Defs.MODELS key of the human body
var mount: StringName = &""         ## &"Destrier" &"Courser" &"Camel" or &"" (on foot)
var is_leader := false          ## carries the banner / is the hero

# --- kinematics (world space, metres, radians; yaw 0 faces +Z) --------------
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var yaw := 0.0
var radius := 0.38
var mass := 80.0
var knock := Vector3.ZERO       ## impulse velocity from charges/boulders, decays in sim
var airborne := false           ## thrown by an impact, sim integrates gravity

# --- stats (copied from Defs at spawn; upgrades modify these) ---------------
var max_hp := 50.0
var hp := 50.0
var armor := 0.0
var attack := 5.0
var defense := 5.0
var charge_bonus := 0.0
var bonus_vs_cav := 0.0
var pierce := false             ## armour-piercing weapon
var shield := 0.0               ## 0..1 frontal missile block chance
var speed_walk := 1.4
var speed_run := 3.5
var missile_range := 0.0        ## 0 = melee only
var missile_damage := 0.0
var reload := 0.0
var ammo := 0

# --- behaviour state --------------------------------------------------------
var state: int = State.IDLE
var alive := true
var target: Soldier             ## current melee/missile target
var target_building: Building   ## current building target (siege, assault, work)
var goal := Vector3.ZERO        ## where the sim steers this soldier now
var has_goal := false
var running := false
var slot := Vector2.ZERO        ## formation slot (x = file offset, y = rank offset) in regiment space
var cooldown := 0.0
var stamina := 1.0
var morale := 1.0               ## individual; regiment.morale is the aggregate
var death_time := -1.0
var killer: Soldier
var embodied := false           ## controlled by the player avatar (sim skips AI steering)

# --- render block: read by the crowd renderer each frame --------------------
var anim: StringName = &"Idle"  ## clip on the human rig (Defs.HUMAN_CLIPS)
var anim_t0 := 0.0              ## Game.time when the clip started
var anim_speed := 1.0
var mount_anim: StringName = &"Idle"   ## clip on the mount rig (Defs.MOUNT_CLIPS)
var mount_anim_t0 := 0.0
var mount_anim_speed := 1.0
var blood := 0.0                ## 0..1 visual blood coverage
var gore := 0                   ## GORE_* bitmask
var visible := true             ## false while embodied/garrisoned/inside siege tower
var tint := Color(1, 1, 1, 1)   ## optional per-soldier variation
var render_handle := -1         ## private to the renderer

# --- economy ----------------------------------------------------------------
var carry_type: StringName = &""
var carry_amount := 0.0
var job := {}                   ## economy-owned scratch (gather target, build target ...)

# --- free scratch, namespace your keys: {"fx.bleed": 1.2} -------------------
var user := {}


func play(clip: StringName, speed := 1.0, restart := false) -> void:
	if clip == anim and not restart:
		anim_speed = speed
		return
	anim = clip
	anim_t0 = Game.time
	anim_speed = speed


func play_mount(clip: StringName, speed := 1.0, restart := false) -> void:
	if clip == mount_anim and not restart:
		mount_anim_speed = speed
		return
	mount_anim = clip
	mount_anim_t0 = Game.time
	mount_anim_speed = speed


func anim_time() -> float:
	return (Game.time - anim_t0) * anim_speed


func is_mounted() -> bool:
	return mount != &""


func forward() -> Vector3:
	return Vector3(sin(yaw), 0.0, cos(yaw))


func def() -> Dictionary:
	return Defs.UNITS.get(type, {})


func height() -> float:
	## Approximate top of head, for hit tests and labels.
	return 3.0 if is_mounted() else 1.8


func is_enemy(other_faction: int) -> bool:
	return faction >= 0 and other_faction >= 0 and faction != other_faction
