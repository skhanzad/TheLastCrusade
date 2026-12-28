extends Soldier
## Sim-private per-soldier state. The sim spawns these; every other module sees a Soldier.
## Fields here are written by sim/*.gd only.

# soldier modes (what the steering does)
const M_FORM := 0       ## keep formation slot
const M_FIGHT := 1      ## melee a target soldier
const M_PATH := 2       ## individual path (workers, stragglers, carried troops)
const M_FLEE := 3       ## routing
const M_CREW := 4       ## siege crew (slot around the engine)
const M_CHARGE := 5     ## cavalry charging a point/target
const M_HIDDEN := 6     ## inside a siege tower / garrison (not steered, not hit)
const M_BUILDING := 7   ## hacking / torching a building or engine
const M_IDLE := 8       ## worker/civilian with nothing to do

var mode := M_FORM

# --- steering: desired velocity / facing / accel / turn rate live in packed
# arrays in sim.gd indexed by idx (_dvx _dvz _face _acc _trn _vx _vz _yw _kf)
var steer_t := 0.0              ## last steer time

# --- melee -----------------------------------------------------------------
var reach := 1.6
var wkind: StringName = &"blade"
var atk_interval := 1.8
var next_atk := 0.0
var strike_at := -1.0
var strike_target: Soldier
var strike_engine: SiegeEngine
var strike_building: Building
var lock_until := 0.0           ## one-shot clip playing until this time
var atk_n := 0                  ## how many enemies currently target me
var charge_t := -100.0          ## time of the last charge impact (bonus decays)
var charge_hits := 0
var braced := false
var hit_t := -100.0
var foe_t := 0.0                ## last time a foe search was done
var target_engine: SiegeEngine

# --- missiles --------------------------------------------------------------
var shoot_start := -1.0
var shoot_at := -1.0
var shot_target: Soldier
var shot_pos := Vector3.ZERO
var shot_building: Building
var shot_engine: SiegeEngine
var arc := true
var mkind: StringName = &"arrow"

# --- movement --------------------------------------------------------------
var path := PackedVector3Array()
var path_i := 0
var slot_i := -1
var rank := 0
var stuck := 0.0
var flee_to := Vector3.ZERO
var land_dmg := 0.0
var walk_speed_clip := 1.4
var run_speed_clip := 3.5
var engine: SiegeEngine          ## crew of / carried by
var climb_t := -1.0              ## siege tower crossing timer
var cross_to := Vector3.ZERO
var cross_top := Vector3.ZERO
var heal_rate := 0.0
var fear := false                ## horse within camel stench range
