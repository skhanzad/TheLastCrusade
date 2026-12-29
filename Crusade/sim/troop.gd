extends Regiment
## Sim-private regiment state (formation anchor, combat mode, morale inputs, AI goal).
## The sim spawns these; every other module sees a Regiment.

const R_FORM := 0       ## formation: march / hold
const R_MELEE := 1      ## released into melee against foes
const R_CHARGE := 2     ## cavalry charge in progress
const R_SKIRMISH := 3   ## horse archers kiting
const R_ROUT := 4
const R_FIRE := 5       ## standing and shooting
const R_ASSAULT := 6    ## attacking a building

var mode := R_FORM
var alive: Array[Soldier] = []
var slot_map: Array = []        ## slot index -> Soldier (null = hole)
var slots_dirty := true
var files_eff := 10

# formation anchor = front-centre of rank 0
var anchor := Vector3.ZERO
var ayaw := 0.0
var basis := Basis.IDENTITY
var anchor_moving := false
var speed := 1.3                ## march speed (walk or run) after fatigue
var walk := 1.3
var runv := 3.2
var cvel := Vector3.ZERO
var quick := false              ## quick march (AI approach): faster walk, little fatigue
var radius := 8.0               ## bounding radius around the centre
var depth := 4.0
var width := 10.0
var avg_err := 0.0
var path_goal := Vector3.INF
var arrived := false

# role flags
var role_s: StringName = &"infantry"
var is_cav := false
var is_ranged := false
var is_skirm := false
var is_spear := false
var is_siege := false
var is_general := false
var is_hero := false
var horse := false              ## mounted on horses (camels scare them)
var camel := false
var mrange := 0.0
var marc := true
var mreload := 4.0
var discipline := 1.0
var mass := 80.0
var tire := 1.0                 ## fatigue gain multiplier = 1 / Defs "stamina" (heavies tire faster)

# combat
var foes: Array = []            ## nearby enemy regiments (sorted by distance)
var foe_d := INF                ## distance to nearest enemy regiment (edge to edge)
var near_enemy := false         ## an enemy regiment is close enough for soldiers to look for foes
var target_reg: Regiment        ## current combat target
var fire_target: Regiment
var fire_building: Building
var volley_t := 0.0
var melee_t := 0.0              ## time spent in melee this engagement
var charge_started := -100.0
var charge_impacted := false
var braced := false
var engaged_t := -100.0
var withdraw_until := 0.0

# morale inputs
var recent_loss := 0.0
var flank_hits := 0.0
var shock := 0.0
var rout_t := 0.0
var routs := 0
var last_rout_end := -100.0
var fled := false

# siege
var carried_by: SiegeEngine
var crossing := false

# AI (sim/tactics)
var ai_goal: StringName = &""
var ai_pos := Vector3.ZERO
var ai_t := 0.0
var ai_role: StringName = &""   ## field general assignment: line ranged wing_l wing_r reserve siege skirm support
var ai_state := 0
var ai_state_t := 0.0
var ai_home := Vector3.ZERO
