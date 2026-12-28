class_name Lord
extends RefCounted
## A noble (historical or generated) or the player character.

var id := 0
var key: StringName = &""
var name := ""
var title := ""                       ## "King of Jerusalem", "Emir of Damascus", "Lord of ..."
var faction := -1
var culture: StringName = &"crusader"
var model: StringName = &"Knight"     ## assets/units model used for portraits and map figure
var is_player := false
var alive := true
var captive_of := -1                  ## party id holding him, -1 free
var renown := 0.0                     ## Bannerlord-style clan tier / party size limit
var gold := 0.0
var party := -1                       ## Party id (-1: none, e.g. captive or resting in a fief)
var fiefs: Array[int] = []            ## Settlement ids
var traits := {}                      ## &"valor", &"mercy", &"honor", &"calculating": -2..2
var relation := {}                    ## lord id -> -100..100
var user := {}
