extends RefCounted
## "The Last Crusade — Holy War 1187": the 2-minute trailer.
## Six sequences, each filmed in its own run (see Workflows/Trailer/render.sh):
##   dawn      marsh at first light: mist, herons, Templar scouts wading
##   field     the two hosts (the Kingdom, then the Sultanate on its ridge) and the clash
##   dusk      fire arrows over a dry slope at sunset; the grass catches
##   siege     the Ayyubid citadel: trebuchets, boulders on ashlar, tower, ram, breach, tower collapse
##   night     the citadel's fortifications burning at night
##   aftermath smoke over the ruins at sunrise; the title
## Shots are over-covered; Workflows/Trailer/edit.json picks and trims them into the cut.
## Respect rules: only military fortifications (walls, towers, gates, keeps) are destroyed or burnt;
## no mosque, church or sacred text anywhere; both hosts are shown with dignity.

const STANCE_HOLD := 3


static func V(x: float, y: float, z: float) -> Vector3:
	return Vector3(x, y, z)


func sequences() -> Dictionary:
	return {"dawn": dawn(), "field": field(), "dusk": dusk(), "siege": siege(), "night": night(), "aftermath": aftermath()}


# =============================================================================
# 1. DAWN — the marsh
# =============================================================================
func dawn() -> Dictionary:
	return {
		"order": 1, "biome": &"marsh", "seed": 1187, "time": 0.268, "weather": &"haze", "preroll": 3.0,
		"grade": {"exposure": 1.05, "saturation": 0.9, "contrast": 1.05, "high_tint": Vector3(0.035, 0.012, -0.02), "shadow_tint": Vector3(-0.01, 0.0, 0.025)},
		"setup": [
			{"do": "find", "name": "pool", "near": V(230, 0, 130), "r": 140, "want": "wet", "depth": 0.4, "step": 6.0},
			{"do": "sunward", "name": "sp", "from": "pt:pool", "dist": 0.0},
			{"do": "point", "name": "ride_from", "at": ["pt:sp", V(-45, 0, -70)]},
			{"do": "point", "name": "ride_to", "at": ["pt:sp", V(30, 0, 60)]},
			{"do": "reg", "name": "scouts", "unit": "Knights", "side": 0, "at": "pt:ride_from", "face": "pt:ride_to", "size": 12},
		],
		"shots": [
			# sun on the right, glinting pools; not into the sun (the haze would bloom it white)
			{"name": "A1 marsh aerial", "dur": 6.0, "fade_in": 2.0,
				"cam": {"type": "path", "pos": [["pt:sp", V(-150, 46, -170)], ["pt:sp", V(-95, 34, -95)]], "look": [["pt:sp", V(40, 0, 40)], ["pt:sp", V(60, 0, 80)]],
					"fov": 40, "ease": "sine", "shake": 0.08},
				"grade": {"exposure": 0.94, "contrast": 1.1},
				"title": {"at": 1.6, "dur": 4.0, "lines": [["ANNO DOMINI MCLXXXVII", "title_bold", 46, "gold"], ["٥٨٣ هـ", "naskh_bold", 44, "gold", "ar"]], "marks": true, "fade": 1.0}},
			# a small open pool in the reed bed around the bird; long lens into the low sun
			{"name": "A2 heron at sunrise", "dur": 4.0,
				"pre": [{"do": "clear", "where": [["wader:pool", V(0, 0, 0)], ["wader:pool", V(1.5, 0, -6)], ["wader:pool", V(2.4, 0, -11)]], "r": 5.5}],
				"cam": {"type": "path", "pos": [["wader:pool", V(2.6, 1.0, -13)], ["wader:pool", V(2.0, 0.9, -10)]], "look": ["wader:pool", V(0, 0.7, 0), "abs"],
					"fov": 16, "ease": "linear", "shake": 0.1, "dof": {"amount": 0.1, "far_k": 0.3}}},
			{"name": "A3 riders wading", "dur": 4.5,
				"pre": [{"do": "move", "regs": ["scouts"], "to": "pt:ride_to", "face": "pt:ride_to"}],
				"wait": {"time": 3.0},
				"cam": {"type": "track", "target": "reg:scouts", "off": [V(-20, 5.2, 2), V(-18, 4.8, 7)], "look_off": V(0, 1.6, 3), "lag": 0.4,
					"fov": 30, "shake": 0.15, "dof": {"amount": 0.05}}},
			{"name": "A4 templar close", "dur": 3.5,
				"cam": {"type": "track", "target": "lead:scouts", "off": [V(2.0, 2.4, 7.5), V(1.4, 2.3, 6.0)], "look_off": V(0, 2.5, 0), "lag": 0.25,
					"fov": 24, "shake": 0.2, "dof": {"amount": 0.14, "far_k": 0.25}}},
			# from behind, riding into the low sun: silhouettes against the bright sky
			{"name": "A5 riders silhouette", "dur": 4.0,
				"cam": {"type": "track", "target": "reg:scouts", "off": [V(-2.5, 3.0, -10), V(-2.0, 2.9, -8)], "look_off": V(0, 2.6, 8), "lag": 0.5,
					"fov": 34, "shake": 0.1, "dof": {"amount": 0.08, "near": true}}, "fade_out": 0.6},
		]}


# =============================================================================
# 2. FIELD — the two hosts and the clash (Jordan valley)
# =============================================================================
func field() -> Dictionary:
	return {
		"order": 2, "biome": &"river", "seed": 1187, "time": 0.36, "weather": &"clear", "preroll": 4.0, "scale": 1.2,
		"grade": {"exposure": 1.04, "saturation": 0.96, "contrast": 1.08},
		"setup": [
			{"do": "point", "name": "cru", "at": V(-244, 0, -84), "face": 135.0},
			{"do": "point", "name": "ayy", "at": V(-60, 0, -268), "face": 315.0},
			{"do": "point", "name": "mid", "at": V(-150, 0, -178), "face": 135.0},
			{"do": "army", "side": 0, "at": "pt:cru", "face": "pt:ayy", "group": "kingdom", "lines": [
				{"depth": 0, "units": [["Spearmen", 2, "spL"], ["MenAtArms", 2, "maa"], ["Spearmen", 2, "sp"], ["MenAtArms", 1, "maaR"], ["Spearmen", 1, "spR"]]},
				{"depth": 26, "units": [["Archers", 2, "arch"], ["Crossbowmen", 2, "xbow"]]},
				{"depth": -4, "shift": -190, "units": [["Knights", 2, "knL"]]},
				{"depth": -4, "shift": 190, "units": [["Hospitallers", 2, "knR"], ["Turcopoles", 1, "turc"]]},
				{"depth": -28, "units": [["Axemen", 1, "axe"], ["HospitallerSergeants", 1, "hsg"], ["BaronsHousehold", 1, "baron"]]},
				{"depth": -55, "units": [["KingsRetinue", 1, "king"]]},
				{"depth": -90, "units": [["Trebuchet", 1, "treb"]]},
			]},
			{"do": "army", "side": 1, "at": "pt:ayy", "face": "pt:cru", "group": "sultanate", "lines": [
				{"depth": 0, "units": [["Ahdath", 2, "ahdL"], ["Ghilman", 2, "ghil"], ["Ahdath", 2, "ahd"], ["Jandariya", 1, "jand"]]},
				{"depth": 20, "units": [["Bowmen", 2, "bow"], ["Naffatun", 1, "naff"], ["SyrianCrossbowmen", 1, "sxb"]]},
				{"depth": -6, "shift": -180, "units": [["Mamluks", 2, "mamL"]]},
				{"depth": -6, "shift": 180, "units": [["KurdishCavalry", 1, "kurd"], ["HorseArchers", 2, "ha"]]},
				{"depth": -30, "units": [["CamelArchers", 1, "camel"], ["TawashiLancers", 1, "tawashi"], ["Jandariya", 1, "jandB"], ["BedouinLancers", 1, "bedu"]]},
				{"depth": -52, "units": [["SultansHalqa", 1, "sultan"]]},
			]},
			{"do": "stance", "regs": ["kingdom", "sultanate"], "stance": STANCE_HOLD, "fire": false},
		],
		"shots": [
			# --- the Kingdom -------------------------------------------------------
			{"name": "B1 crane reveal kingdom", "dur": 5.0, "fade_in": 0.8,
				"cam": {"type": "path", "pos": [["reg:sp0", V(3, 1.1, 10)], ["reg:sp0", V(-4, 9, 26)], ["reg:sp0", V(-22, 30, 62)]],
					"look": [["reg:sp0", V(0, 1.9, 0)], ["reg:sp0", V(-6, 1, -10)], ["pt:cru", V(0, 0, -20)]], "fov": 40, "ease": "inout", "shake": 0.1,
					"dof": {"amount": [0.1, 0.0]}},
				"title": {"at": 1.5, "dur": 3.4, "lines": [["Regnum Hierosolymitanum", "blackletter", 58, "gold_bright"], ["THE KINGDOM OF JERUSALEM", "title", 24, "text"]], "fade": 0.8}},
			{"name": "B2 knights advance", "dur": 4.0,
				"pre": [{"do": "move", "regs": ["knL0", "knL1"], "to": ["reg:knL0", V(-14, 0, 70)], "face": "pt:ayy"}],
				"wait": {"time": 2.5},
				"cam": {"type": "track", "target": "reg:knL1", "off": [V(18, 2.0, 10), V(16, 2.0, 16)], "look_off": V(-4, 2.2, 0), "lag": 0.5, "fov": 30, "shake": 0.15,
					"dof": {"amount": 0.06}}},
			{"name": "B3 spears march low", "dur": 3.5,
				"pre": [{"do": "point", "name": "b3", "at": ["reg:sp1", V(2.5, 0, 13)]},
					{"do": "move", "regs": ["sp1"], "to": ["reg:sp1", V(0, 0, 40)], "face": "pt:ayy"}],
				"wait": {"time": 1.5},
				"cam": {"type": "static", "pos": ["pt:b3", V(0, 0.55, 0)], "look": ["reg:sp1", V(0, 1.5, 0)], "lag": 0.4, "fov": 34, "shake": 0.12,
					"dof": {"amount": 0.08, "near": true}}},
			{"name": "B4 the king", "dur": 3.5,
				"cam": {"type": "orbit", "center": "lead:king", "rel": true, "r": [7.5, 6.5], "h": [2.6, 2.3], "ang": [25, 60], "look": ["lead:king", V(0, 2.5, 0)],
					"fov": 28, "shake": 0.12, "dof": {"amount": 0.12}}},
			# over the spearmen's shoulders toward the ridge where the Sultanate waits
			{"name": "B5 over the host to the ridge", "dur": 4.0,
				"cam": {"type": "path", "pos": [["reg:sp0", V(1.5, 3.4, -12)], ["reg:sp0", V(1.0, 3.9, -6)]], "look": ["pt:ayy", V(0, 4, 0)], "fov": 28, "ease": "inout", "shake": 0.08,
					"dof": {"amount": 0.05, "near": true}}},
			# --- the Sultanate --------------------------------------------------
			{"name": "B7 the sultan", "dur": 3.5,
				"pre": [{"do": "clear", "where": ["lead:sultan", V(0, 0, 0)], "r": 13.0}],
				"cam": {"type": "orbit", "center": "lead:sultan", "rel": true, "r": [8.0, 7.0], "h": [2.7, 2.4], "ang": [-40, -5], "look": ["lead:sultan", V(0, 2.5, 0)],
					"fov": 28, "shake": 0.12, "dof": {"amount": 0.12}}},
			# the Sultanate's title rides on its mamluk line: a dignified, open frame (its infantry stand in a village)
			{"name": "B8 mamluks on the crest", "dur": 5.0,
				"cam": {"type": "path", "pos": [["reg:mamL0", V(14, 1.1, 17)], ["reg:mamL0", V(6, 1.1, 18)]], "look": ["reg:mamL0", V(0, 2.4, 0)], "fov": 30, "ease": "linear", "shake": 0.1,
					"dof": {"amount": 0.05}},
				"title": {"at": 1.0, "dur": 3.6, "lines": [["الدولة الأيوبية", "kufi_bold", 64, "gold_bright", "ar"], ["THE AYYUBID SULTANATE", "title", 24, "text"]], "fade": 0.8}},
			{"name": "B9 horse archers ride the ridge", "dur": 3.5,
				"pre": [{"do": "move", "regs": ["ha0"], "to": ["reg:ha0", V(-140, 0, 10)], "face": "pt:cru", "run": true}],
				"wait": {"time": 4.0},
				"cam": {"type": "track", "target": "reg:ha0", "off": [V(4, 1.6, 26), V(-6, 1.6, 26)], "look_off": V(0, 2.0, 0), "lag": 0.35, "fov": 30, "shake": 0.2}},
			# --- the clash --------------------------------------------------------
			{"name": "B10 the charge", "dur": 5.5,
				"pre": [
					{"do": "reg", "name": "wallL", "unit": "Ahdath", "side": 1, "at": ["pt:mid", V(-30, 0, 30)], "face": "pt:cru", "stance": STANCE_HOLD, "size": 48},
					{"do": "reg", "name": "wallR", "unit": "Ahdath", "side": 1, "at": ["pt:mid", V(60, 0, 30)], "face": "pt:cru", "stance": STANCE_HOLD, "size": 48},
					{"do": "reg", "name": "chgL", "unit": "Knights", "side": 0, "at": ["pt:mid", V(-30, 0, -120)], "face": "pt:ayy", "size": 24},
					{"do": "reg", "name": "chgR", "unit": "Hospitallers", "side": 0, "at": ["pt:mid", V(60, 0, -150)], "face": "pt:ayy", "size": 24},
					{"do": "reg", "name": "m_maa", "unit": "MenAtArms", "side": 0, "at": ["pt:mid", V(150, 0, -12)], "face": "pt:ayy"},
					{"do": "reg", "name": "m_ghil", "unit": "Ghilman", "side": 1, "at": ["pt:mid", V(150, 0, 12)], "face": "pt:cru"},
					{"do": "reg", "name": "m_axe", "unit": "Axemen", "side": 0, "at": ["pt:mid", V(185, 0, -14)], "face": "pt:ayy"},
					{"do": "reg", "name": "m_jand", "unit": "Jandariya", "side": 1, "at": ["pt:mid", V(185, 0, 14)], "face": "pt:cru"},
					{"do": "reg", "name": "v_arch", "unit": "Archers", "side": 0, "at": ["pt:mid", V(-120, 0, -70)], "face": "pt:ayy", "fire_at_will": false},
					{"do": "reg", "name": "v_tgt", "unit": "Ahdath", "side": 1, "at": ["pt:mid", V(-120, 0, 60)], "face": "pt:cru", "stance": STANCE_HOLD},
					{"do": "attack", "regs": ["chgL"], "target": "wallL"},
					{"do": "sound", "bank": "horn_crusader", "at": ["pt:mid", V(-30, 3, -120)], "db": 4.0},
				],
				"wait": {"near": ["reg:chgL", "reg:wallL"], "lt": 85, "max": 40},
				"sync": {"event": "charge:chgL", "lead": 3.0, "tail": 2.6, "max": 22},
				"speed": [[-0.5, 1.0], [-0.05, 0.3], [1.9, 0.3], [2.6, 0.7]],
				"cam": {"type": "track", "target": "reg:chgL", "off": V(16, 1.5, 6), "look_off": V(-2, 1.9, 9), "lag": 0.22, "fov": 34, "shake": 0.35, "unclamped": true}},
			{"name": "B11 impact reverse", "dur": 4.5,
				"pre": [{"do": "point", "name": "side_wR", "at": ["reg:wallR", V(-30, 0, 6)]}, {"do": "point", "name": "front_wR", "at": ["reg:wallR", V(-5, 0, 3)]},
					{"do": "attack", "regs": ["chgR"], "target": "wallR"},
					{"do": "attack", "regs": ["m_maa"], "target": "m_ghil"}, {"do": "attack", "regs": ["m_ghil"], "target": "m_maa"},
					{"do": "attack", "regs": ["m_axe"], "target": "m_jand"}, {"do": "attack", "regs": ["m_jand"], "target": "m_axe"}],
				"wait": {"near": ["reg:chgR", "reg:wallR"], "lt": 70, "max": 40},
				"sync": {"event": "charge:chgR", "lead": 2.2, "tail": 2.4, "max": 20},
				"speed": [[-0.4, 1.0], [0.0, 0.25], [2.0, 0.25], [2.4, 0.6]],
				# side-on: the knights strike the spear wall across the frame
				"cam": {"type": "static", "pos": ["pt:side_wR", V(0, 2.2, 0)], "look": ["pt:front_wR", V(0, 1.8, 0)], "fov": 34, "shake": 0.3}},
			{"name": "B12 melee close", "dur": 3.5,
				"wait": {"engaged": "m_maa", "max": 30},
				"cam": {"type": "track", "target": "front:m_maa", "off": [V(7.5, 2.3, 1.0), V(6.8, 2.2, 2.0)], "look_off": V(0, 1.5, 2.0), "lag": 0.3, "fov": 30,
					"shake": 0.9, "shake_freq": 0.9, "dof": {"amount": 0.12}}},
			{"name": "B13 axes and blood", "dur": 3.0,
				"wait": {"engaged": "m_axe", "max": 10},
				"speed": [[0.0, 0.6], [3.0, 0.6]],
				"cam": {"type": "track", "target": "front:m_axe", "off": [V(-8.0, 2.3, 3.0), V(-7.2, 2.2, 3.5)], "look_off": V(0, 1.5, 1.5), "lag": 0.3, "fov": 28,
					"shake": 0.8, "shake_freq": 1.0, "dof": {"amount": 0.12}}},
			{"name": "B14 volley loosed", "dur": 3.0,
				"actions": [{"at": 0.3, "do": "volley", "regs": ["v_arch"], "spread": 14, "over": 0.7, "dmg": 10, "where": "reg:v_tgt"}],
				"cam": {"type": "path", "pos": [["reg:v_arch", V(4, 0.8, -8)], ["reg:v_arch", V(3, 0.9, -6)]], "look": ["reg:v_arch", V(0, 18, 45)], "fov": 46, "shake": 0.15}},
			{"name": "B15 arrows fall", "dur": 5.0,
				"pre": [{"do": "clear", "where": ["reg:v_tgt", V(0, 0, 0)], "r": 20.0}, {"do": "clear", "where": ["reg:v_tgt", V(-13, 0, 4)], "r": 6.0}],
				"actions": [{"at": 0.0, "do": "volley", "regs": ["v_arch"], "spread": 12, "over": 0.5, "dmg": 10, "where": "reg:v_tgt"}],
				# low on the target line's flank: the shafts come down into the ranks across the frame
				"cam": {"type": "path", "pos": [["reg:v_tgt", V(-14, 1.0, 5)], ["reg:v_tgt", V(-12, 1.1, 4)]], "look": ["reg:v_tgt", V(2, 1.6, 0)], "fov": 34, "shake": 0.2,
					"dof": {"amount": 0.05}}},
			{"name": "B16 hosts collide aerial", "dur": 4.5,
				"pre": [{"do": "ai", "regs": ["kingdom"], "goal": "attack", "at": "pt:ayy"}, {"do": "ai", "regs": ["sultanate"], "goal": "attack", "at": "pt:cru"},
					{"do": "stance", "regs": ["kingdom", "sultanate"], "stance": 0, "fire": true}],
				"wait": {"engaged": "sp0", "max": 70},
				"ff": 2.5,
				"cam": {"type": "orbit", "center": "reg:sp0", "rel": true, "r": 75, "h": [30, 24], "ang": [-140, -115], "look": ["reg:sp0", V(0, 0, 6)], "fov": 40, "shake": 0.05},
				"fade_out": 0.4},
		]}


# =============================================================================
# 3. DUSK — fire arrows
# =============================================================================
func dusk() -> Dictionary:
	return {
		"order": 3, "biome": &"river", "seed": 1187, "time": 0.722, "weather": &"clear", "preroll": 3.0,
		"grade": {"exposure": 1.02, "saturation": 1.0, "contrast": 1.1, "high_tint": Vector3(0.05, 0.015, -0.03), "shadow_tint": Vector3(0.0, -0.005, 0.03)},
		"setup": [
			{"do": "find", "name": "slope", "near": V(-290, 0, -360), "r": 110, "want": "flat"},   # open grazing land, away from the hill village
			{"do": "sunward", "name": "ss", "from": "pt:slope", "dist": 0.0},
			{"do": "reg", "name": "f_arch", "unit": "Archers", "side": 0, "at": ["pt:ss", V(0, 0, -55)], "face": "pt:ss", "fire_at_will": false},
			{"do": "reg", "name": "f_arch2", "unit": "Archers", "side": 0, "at": ["pt:ss", V(36, 0, -50)], "face": "pt:ss", "fire_at_will": false},
			{"do": "reg", "name": "f_foe", "unit": "Ahdath", "side": 1, "at": ["pt:ss", V(0, 0, 75)], "face": "pt:ss", "stance": STANCE_HOLD},
			{"do": "reg", "name": "f_foe2", "unit": "Ghilman", "side": 1, "at": ["pt:ss", V(40, 0, 80)], "face": "pt:ss", "stance": STANCE_HOLD},
			{"do": "fire_arrows", "regs": ["f_arch", "f_arch2"], "on": true},
		],
		"shots": [
			{"name": "C1 archers against the sun", "dur": 4.0, "fade_in": 0.5,
				"actions": [{"at": 1.9, "do": "volley", "regs": ["f_arch"], "spread": 18, "over": 0.5, "fire": true, "ground": true, "where": ["pt:ss", V(0, 0, 45)]}],
				"cam": {"type": "path", "pos": [["reg:f_arch", V(-9, 0.8, -7)], ["reg:f_arch", V(-7, 0.8, -5)]], "look": ["reg:f_arch", V(0, 3.0, 20)], "fov": 34, "shake": 0.15,
					"dof": {"amount": 0.06}}},
			{"name": "C2 fire arcs across the sky", "dur": 3.5,
				"pre": [{"do": "clear", "where": ["pt:ss", V(14, 0, 20)], "r": 9.0}],
				"actions": [{"at": 0.2, "do": "volley", "regs": ["f_arch2"], "spread": 16, "over": 0.6, "fire": true, "ground": true, "where": ["pt:ss", V(30, 0, 50)]}],
				"cam": {"type": "static", "pos": ["pt:ss", V(14, 1.0, 20)], "look": ["pt:ss", V(10, 22, -30)], "fov": 50, "shake": 0.15}},
			{"name": "C3 the grass catches", "dur": 4.5,
				"pre": [{"do": "volley", "regs": ["f_arch", "f_arch2"], "spread": 20, "over": 0.6, "fire": true, "ground": true, "where": ["pt:ss", V(15, 0, 40)]}],
				"wait": {"time": 2.5},
				"actions": [
					{"at": 0.0, "do": "fire", "r": 3.0, "intensity": 0.9, "where": ["pt:ss", V(10, 0, 38)], "ground": true},
					{"at": 0.6, "do": "fire", "r": 2.5, "intensity": 0.8, "where": ["pt:ss", V(22, 0, 44)], "ground": true},
					{"at": 1.3, "do": "fire", "r": 3.5, "intensity": 1.0, "where": ["pt:ss", V(-2, 0, 46)], "ground": true},
					{"at": 2.0, "do": "move", "regs": ["f_foe"], "to": ["pt:ss", V(0, 0, 20)], "face": "pt:ss"}],
				"cam": {"type": "path", "pos": [["pt:ss", V(18, 0.7, 26)], ["pt:ss", V(14, 0.9, 24)]], "look": ["pt:ss", V(10, 1.2, 44)], "fov": 32, "shake": 0.15,
					"dof": {"amount": 0.07, "near": true}}},
			{"name": "C4 line of fire wide", "dur": 4.0,
				"pre": [{"do": "volley", "regs": ["f_arch", "f_arch2"], "spread": 26, "over": 0.8, "fire": true, "ground": true, "where": ["pt:ss", V(20, 0, 55)]}],
				"wait": {"time": 3.0},
				"cam": {"type": "path", "pos": [["pt:ss", V(-60, 22, -20)], ["pt:ss", V(-55, 18, 0)]], "look": ["pt:ss", V(15, 0, 45)], "fov": 38, "shake": 0.06},
				"fade_out": 0.5},
		]}


# =============================================================================
# 4. SIEGE — the citadel (day)
# =============================================================================
func _citadel_setup() -> Array:
	return [
		{"do": "point", "name": "c0", "at": V(590, 0, -222)},
		{"do": "point", "name": "camp", "at": V(440, 0, -470)},
		{"do": "citadel", "name": "cit", "side": 1, "at": "pt:c0", "face": "pt:camp", "radius": 44.0, "sides": 8,
			"inner": [[&"BowyersYard", V(-20, 0, -14), 0.0, "cit_yard"], [&"CitadelBarracks", V(19, 0, -16), 180.0, "cit_barracks"]]},
		{"do": "point", "name": "cf", "at": "pt:c0", "face": "pt:camp"},
	]


func siege() -> Dictionary:
	var setup := _citadel_setup()
	# The trebuchets and mangonels are only brought up in D2: idle engines pick their own targets (and
	# would bring the featured wall and tower down before their shots).
	setup.append_array([
		{"do": "reg", "name": "tower", "unit": "SiegeTower", "side": 0, "at": V(592, 0, -271.5), "face": "bld:cit_w7_0"},   # ~22 m from its wall (it rolls ~1 m/s)
		# on the gate's axis ~9.5 m out (the gate's local -z is outward); it holds until D5 orders it in
		{"do": "reg", "name": "ram", "unit": "BatteringRam", "side": 0, "at": ["bld:cit_gate", V(0, 0, -9.5)], "face": "bld:cit_gate"},
		{"do": "army", "side": 0, "at": ["pt:cf", V(0, 0, 125)], "face": "pt:c0", "group": "assault", "lines": [
			{"depth": 0, "units": [["MenAtArms", 2, "s_maa"], ["Spearmen", 2, "s_sp"], ["Axemen", 1, "s_axe"]]},
			{"depth": 22, "units": [["Crossbowmen", 2, "s_xbow"], ["Archers", 1, "s_arch"]]},
			{"depth": -30, "units": [["Hospitallers", 1, "s_hosp"], ["Knights", 1, "s_kn"], ["KingsRetinue", 1, "s_king"]]},
		]},
		{"do": "reg", "name": "d_bow", "unit": "Bowmen", "side": 1, "at": ["pt:cf", V(-8, 0, 30)], "face": "pt:camp", "stance": STANCE_HOLD},
		{"do": "reg", "name": "d_bow2", "unit": "Bowmen", "side": 1, "at": ["pt:cf", V(20, 0, 26)], "face": "pt:camp", "stance": STANCE_HOLD},
		{"do": "reg", "name": "d_jand", "unit": "Jandariya", "side": 1, "at": ["pt:cf", V(0, 0, 16)], "face": "pt:camp", "stance": STANCE_HOLD},
		{"do": "props", "items": [["Camp", ["pt:cf", V(-30, 0, 330)], 160.0], ["Camp", ["pt:cf", V(-8, 0, 340)], 200.0], ["Camp", ["pt:cf", V(18, 0, 332)], 180.0],
			["Wagon", ["pt:cf", V(40, 0, 320)], 30.0], ["Timber", ["pt:cf", V(-48, 0, 300)], 10.0], ["Ammunition", ["pt:cf", V(10, 0, 268)], 0.0],
			["Ammunition", ["pt:cf", V(-18, 0, 266)], 90.0], ["Crates", ["pt:cf", V(30, 0, 270)], 0.0], ["Barrels", ["pt:cf", V(34, 0, 266)], 0.0]]},
		{"do": "stance", "regs": ["assault", "ram"], "stance": STANCE_HOLD, "fire": false},
		# the garrison holds its arrows (they would shoot the tower and ram crews before the docking shots)
		{"do": "stance", "regs": ["d_bow", "d_bow2", "d_jand"], "stance": STANCE_HOLD, "fire": false},
	])
	return {
		"order": 4, "biome": &"river", "seed": 1187, "time": 0.6, "weather": &"clear", "preroll": 6.0,
		"grade": {"exposure": 1.03, "saturation": 0.95, "contrast": 1.08},
		"setup": setup,
		"shots": [
			{"name": "D1 citadel establishing", "dur": 6.0, "fade_in": 0.6,
				"cam": {"type": "orbit", "center": "pt:cf", "rel": true, "r": [175, 150], "h": [60, 44], "ang": [-28, -8], "look": ["pt:cf", V(0, 8, 0)], "fov": 36, "ease": "sine", "shake": 0.05},
				"title": {"at": 1.4, "dur": 3.8, "lines": [["THE SIEGE", "title_bold", 44, "gold_bright"], ["", "", 220, "gold", "rule"]], "fade": 0.9}},
			# render order: tower and ram before the engines come up (stray boulders and splash otherwise
			# wreck them); the cut (edit.json) puts them after the bombardment
			{"name": "D4 siege tower docks", "dur": 4.0,
				"pre": [{"do": "attack_bld", "regs": ["tower"], "target": "cit_w7_0"}],
				"sync": {"cond": {"docked": "tower"}, "lead": 3.0, "tail": 1.8, "max": 40},
				# the tower stands 1.3x (its bridge meets the 6 m wall walk): pulled back to hold it whole
				"grade": {"exposure": 1.15},
				"cam": {"type": "track", "target": "eng:tower", "off": V(-21, 2.6, -13), "look_off": V(0, 7.5, 4), "lag": 0.4, "fov": 40, "shake": 0.15, "unclamped": true}},
			# the real ram: it lines up on the gate's axis, rolls into the passage and batters the doors
			# (fired:ram is the start of a swing; the blow lands 0.65 x 3.5 s later)
			{"name": "D5 ram at the gate", "dur": 4.5,
				# a 1-point hit marks the gate as being worked by the sim, so the economy's siege fallback
				# (it hits for engines in reach when nothing else has for 12 s) stays out of the shot
				"pre": [{"do": "damage", "bld": "cit_gate", "amount": 1.0, "kind": "arrow"}, {"do": "attack_bld", "regs": ["ram"], "target": "cit_gate"}],
				"sync": {"event": "fired:ram", "lead": 0.6, "tail": 3.4, "max": 45},
				"grade": {"exposure": 1.15},
				"cam": {"type": "drift", "pos": ["bld:cit_gate", V(-10, 1.8, -15.5)], "vel": V(0.15, 0, 0.1), "look": ["bld:cit_gate", V(-0.5, 3.0, -3.5)], "fov": 42,
					"shake": 0.3, "unclamped": true, "dof": {"amount": 0.03}}},
			{"name": "D2 trebuchet looses", "dur": 4.0,
				"pre": [
					{"do": "army", "side": 0, "at": ["pt:cf", V(0, 0, 250)], "face": "pt:c0", "group": "engines", "lines": [
						{"depth": 0, "gap": 22, "units": [["Trebuchet", 3, "treb"]]},
						{"depth": 70, "gap": 30, "units": [["Mangonel", 2, "mang"]]},
					]},
					# targets kept clear of the featured pieces (t0, t1, wf_r_0, w7_0 and its tower, the gate)
					{"do": "attack_bld", "regs": ["treb1"], "target": "cit_keep"}, {"do": "attack_bld", "regs": ["treb0"], "target": "cit_keep"},
					{"do": "attack_bld", "regs": ["treb2"], "target": "cit_w6_1"}, {"do": "attack_bld", "regs": ["mang0"], "target": "cit_w2_1"},
					{"do": "attack_bld", "regs": ["mang1"], "target": "cit_w6_0"}],
				"wait": {"deployed": "treb1", "max": 40},
				"sync": {"event": "fired:treb1", "lead": 1.4, "tail": 2.6, "max": 30},
				"speed": [[-0.3, 1.0], [0.1, 0.45], [1.6, 0.45], [2.2, 1.0]],
				"cam": {"type": "drift", "pos": ["eng:treb1", V(-14, 1.2, -6)], "vel": V(0.25, 0.05, 0.0), "look": ["eng:treb1", V(0, 7, 2)], "fov": 40, "shake": 0.1, "unclamped": true}},
			{"name": "D3 boulder on ashlar", "dur": 3.5,
				"pre": [{"do": "point", "name": "t0cam", "at": ["bld:cit_t0", V(-16, 0, 24)]}, {"do": "clear", "where": ["pt:t0cam", V(0, 0, 0)], "r": 9.0}],
				"actions": [{"at": 0.0, "do": "boulder", "from": ["eng:treb1", V(0, 11, 2)], "to": "bld:cit_t0", "dmg": 450, "splash": 5.0}],
				"sync": {"event": "hit_boulder:cit_t0", "lead": 1.3, "tail": 2.2, "max": 12},
				"speed": [[-0.2, 1.0], [0.0, 0.35], [1.4, 0.35], [2.0, 0.8]],
				"cam": {"type": "drift", "pos": ["pt:t0cam", V(0, 3.0, 0)], "vel": V(0, 0.15, 0), "look": ["bld:cit_t0", V(0, 6, 0)], "fov": 34, "shake": 0.2, "unclamped": true}},
			{"name": "D6 the wall breaks", "dur": 4.0,
				# outside, below the front: tower t1 on the left, the breach centre, the gate (and ram) on the right
				"pre": [{"do": "point", "name": "w01", "at": ["pt:cf", V(-14, 0, 66)]}, {"do": "clear", "where": [["pt:w01", V(0, 0, 0)], ["pt:cf", V(-9, 0, 52)]], "r": 10.0},
					{"do": "damage", "bld": "cit_wf_r_0", "amount": 1800, "kind": "boulder"}],
				"on": [{"on": "hit_boulder:cit_wf_r_0", "do": "destroy", "bld": "cit_wf_r_0"}],
				"actions": [{"at": 0.2, "do": "boulder", "from": ["eng:treb0", V(0, 11, 2)], "to": "bld:cit_wf_r_0", "dmg": 450, "splash": 5.0}],
				"sync": {"event": "destroyed:cit_wf_r_0", "lead": 1.2, "tail": 2.8, "max": 12},
				"speed": [[-0.2, 1.0], [0.1, 0.4], [2.0, 0.4], [2.8, 1.0]],
				"cam": {"type": "drift", "pos": ["pt:w01", V(0, 4, 0)], "vel": V(0, 0.1, 0), "look": ["bld:cit_wf_r_0", V(0, 3, 0)], "fov": 34, "shake": 0.25, "unclamped": true}},
			{"name": "D7 the tower falls", "dur": 5.0,
				"pre": [{"do": "point", "name": "t1cam", "at": ["bld:cit_t1", V(-12, 0, 30)]},
					{"do": "damage", "bld": "cit_t1", "amount": 3800, "kind": "boulder"}],
				"on": [{"on": "hit_boulder:cit_t1", "do": "destroy", "bld": "cit_t1"}],
				"actions": [{"at": 0.2, "do": "boulder", "from": ["eng:treb2", V(0, 11, 2)], "to": "bld:cit_t1", "dmg": 450, "splash": 5.0}],
				"sync": {"event": "destroyed:cit_t1", "lead": 1.0, "tail": 3.8, "max": 12},
				"speed": [[-0.2, 1.0], [0.05, 0.25], [3.0, 0.25], [3.8, 0.8]],
				"cam": {"type": "drift", "pos": ["pt:t1cam", V(0, 1.5, 0)], "vel": V(0, 0, 0), "look": ["bld:cit_t1", V(0, 7, 0)], "fov": 40, "shake": 0.2, "unclamped": true}},
			{"name": "D8 storm the breach", "dur": 4.0,
				"pre": [{"do": "attack_bld", "regs": ["s_maa1", "s_sp0", "s_axe0"], "target": "cit_keep"},
					{"do": "sound", "bank": "war_cry_crusader", "at": ["reg:s_maa1", V(0, 2, 0)], "db": 3.0}],
				"wait": {"time": 4.0},
				"cam": {"type": "track", "target": "reg:s_maa1", "off": [V(3, 1.8, -9), V(2, 1.9, -7)], "look_off": V(0, 2.0, 12), "lag": 0.3, "fov": 38, "shake": 0.5},
				"fade_out": 0.5},
		]}


# =============================================================================
# 5. NIGHT — the fortifications burn
# =============================================================================
func night() -> Dictionary:
	var setup := _citadel_setup()
	setup.append_array([
		# the host below the mound (the citadel stands on a 14 m tell: plateau to ~55 m, then the slope)
		{"do": "army", "side": 0, "at": ["pt:cf", V(0, 0, 96)], "face": "pt:c0", "group": "host", "lines": [
			{"depth": 0, "units": [["MenAtArms", 2, "n_maa"], ["Spearmen", 2, "n_sp"]]},
			{"depth": 20, "units": [["Archers", 3, "n_arch"]]},
		]},
		{"do": "stance", "regs": ["host"], "stance": STANCE_HOLD, "fire": false},
		{"do": "destroy", "bld": ["cit_wf_r_0", "cit_t1"]},   # what fell in the siege
		{"do": "ignite", "bld": ["cit_keep", "cit_yard", "cit_barracks", "cit_gate", "cit_t0"], "amount": 300, "keep_hp": true},
		{"do": "fire", "where": ["pt:cf", V(-18, 0, 30)], "r": 3.5, "intensity": 1.0},
		{"do": "fire", "where": ["pt:cf", V(12, 0, 34)], "r": 3.0, "intensity": 1.0},
		{"do": "fire", "where": ["bld:cit_wf_r_0", V(0, 0, 0)], "r": 4.0, "intensity": 1.0},
		{"do": "fire", "where": ["bld:cit_t1", V(0, 0, 0)], "r": 4.5, "intensity": 1.0},
		{"do": "smoke", "where": ["pt:cf", V(0, 0, 0)], "size": 12.0, "dur": 400.0},
	])
	return {
		"order": 5, "biome": &"river", "seed": 1187, "time": 0.915, "weather": &"clear", "preroll": 14.0,
		"grade": {"exposure": 1.5, "saturation": 1.04, "contrast": 1.1, "lift": Vector3(0.012, 0.012, 0.02), "high_tint": Vector3(0.06, 0.02, -0.03), "shadow_tint": Vector3(-0.01, 0.0, 0.04)},
		"setup": setup,
		"shots": [
			{"name": "E1 citadel burning", "dur": 5.0, "fade_in": 0.6,
				"cam": {"type": "path", "pos": [["pt:cf", V(-46, 6, 150)], ["pt:cf", V(-36, 6, 128)]], "look": ["pt:cf", V(0, 12, 0)], "fov": 30, "shake": 0.06}},
			{"name": "E2 fire volley at night", "dur": 4.0,
				"pre": [{"do": "clear", "where": [["reg:n_arch0", V(-10, 0, -8)], ["reg:n_arch0", V(-4, 0, 6)], ["reg:n_arch0", V(0, 0, 20)]], "r": 10.0}],
				"actions": [{"at": 0.4, "do": "volley", "regs": ["n_arch"], "spread": 16, "over": 0.8, "fire": true, "where": ["pt:cf", V(0, 6, 20)]}],
				"cam": {"type": "static", "pos": ["reg:n_arch0", V(-10, 1.2, -8)], "look": ["reg:n_arch0", V(3, 10, 40)], "fov": 44, "shake": 0.15}},
			# from above the plateau rim so the keep shows over the curtain wall
			{"name": "E3 the keep falls", "dur": 5.0,
				"pre": [{"do": "damage", "bld": "cit_keep", "amount": 6000, "kind": "boulder"}],
				"actions": [{"at": 0.6, "do": "destroy", "bld": "cit_keep"}],
				"sync": {"event": "destroyed:cit_keep", "lead": 0.6, "tail": 4.2, "max": 8},
				"speed": [[-0.2, 1.0], [0.1, 0.3], [3.0, 0.3], [4.0, 0.8]],
				"cam": {"type": "drift", "pos": ["pt:cf", V(-30, 16, 92), "abs"], "vel": V(0, 0.05, 0), "look": ["bld:cit_keep", V(0, 11, 0)], "fov": 36, "shake": 0.2, "unclamped": true}},
			# a last fight before the burning gate: backlit silhouettes
			{"name": "E4 silhouettes before the flames", "dur": 4.0,
				"pre": [{"do": "reg", "name": "e4d", "unit": "Ghilman", "side": 1, "at": ["pt:cf", V(0, 0, 47)], "face": "pt:camp", "size": 24},
					{"do": "reg", "name": "e4a", "unit": "MenAtArms", "side": 0, "at": ["pt:cf", V(0, 0, 62)], "face": "pt:c0", "size": 24},
					{"do": "attack", "regs": ["e4a"], "target": "e4d"}, {"do": "attack", "regs": ["e4d"], "target": "e4a"}],
				"wait": {"engaged": "e4a", "max": 20},
				"cam": {"type": "path", "pos": [["pt:cf", V(5, 1.5, 70)], ["pt:cf", V(3, 1.5, 67)]], "look": ["pt:cf", V(0, 2.6, 48)], "fov": 34, "ease": "linear", "shake": 0.5,
					"dof": {"amount": 0.05}},
				"fade_out": 0.5},
		]}


# =============================================================================
# 6. AFTERMATH — sunrise over the ruins, the title
# =============================================================================
func aftermath() -> Dictionary:
	var setup := _citadel_setup()
	setup.append_array([
		# the fallen of both hosts on the plateau before the breached gate; a few survivors stand over them
		{"do": "reg", "name": "x_maa", "unit": "MenAtArms", "side": 0, "at": ["pt:cf", V(-6, 0, 54)], "face": "pt:c0"},
		{"do": "reg", "name": "x_sp", "unit": "Spearmen", "side": 0, "at": ["pt:cf", V(16, 0, 56)], "face": "pt:c0"},
		{"do": "reg", "name": "x_ghil", "unit": "Ghilman", "side": 1, "at": ["pt:cf", V(0, 0, 47)], "face": "pt:camp"},
		{"do": "reg", "name": "x_ahd", "unit": "Ahdath", "side": 1, "at": ["pt:cf", V(14, 0, 48)], "face": "pt:camp"},
		{"do": "reg", "name": "x_banner", "unit": "Spearmen", "side": 0, "at": ["pt:cf", V(8, 0, 52)], "face": "pt:c0", "size": 6, "stance": STANCE_HOLD},
		{"do": "kill_share", "regs": ["x_maa", "x_sp", "x_ghil", "x_ahd"], "share": 0.85},
		{"do": "destroy", "bld": ["cit_wf_r_0", "cit_wf_r_1", "cit_t0", "cit_t1", "cit_gate", "cit_keep", "cit_w7_0", "cit_yard"]},
		{"do": "fire", "where": ["pt:cf", V(0, 0, 0)], "r": 3.0, "intensity": 0.5},
		{"do": "fire", "where": ["pt:cf", V(-22, 0, 30)], "r": 2.0, "intensity": 0.4},
		{"do": "smoke", "where": ["pt:cf", V(0, 0, 0)], "size": 14.0, "dur": 400.0},
		{"do": "smoke", "where": ["pt:cf", V(24, 0, 28)], "size": 10.0, "dur": 400.0},
	])
	return {
		"order": 6, "biome": &"river", "seed": 1187, "time": 0.275, "weather": &"haze", "preroll": 20.0,
		"grade": {"exposure": 1.04, "saturation": 0.82, "contrast": 1.04, "high_tint": Vector3(0.04, 0.012, -0.02), "shadow_tint": Vector3(-0.005, 0.0, 0.03)},
		"setup": setup,
		"shots": [
			{"name": "F1 smoke over the ruins", "dur": 6.0, "fade_in": 1.2,
				"cam": {"type": "path", "pos": [["pt:cf", V(-30, 30, 95)], ["pt:cf", V(-45, 48, 150)]], "look": [["pt:cf", V(0, 6, 0)], ["pt:cf", V(0, 12, -10)]], "fov": 38, "ease": "sine", "shake": 0.04}},
			{"name": "F2 the fallen", "dur": 4.5,
				"pre": [{"do": "clear", "where": ["pt:cf", V(-6, 0, 60)], "r": 12.0}],
				"cam": {"type": "path", "pos": [["pt:cf", V(-16, 1.3, 62)], ["pt:cf", V(-12, 1.3, 61)]], "look": ["reg:x_banner", V(0, 1.6, 0)], "fov": 30, "ease": "linear", "shake": 0.06,
					"dof": {"amount": 0.08, "near": true}}},
			{"name": "F3 title", "dur": 7.0, "fade_out": 1.5,
				"cam": {"type": "path", "pos": [["pt:cf", V(40, 14, 190)], ["pt:cf", V(36, 16, 205)]], "look": ["pt:cf", V(0, 10, 0)], "fov": 34, "ease": "linear", "shake": 0.03},
				"grade": {"exposure": 0.8},
				"title": {"at": 0.6, "dur": 6.4, "fade": 1.1, "drift": 0.04, "spacing": 0, "lines": [
					["THE LAST", "title_black", 64, "gold_bright"], ["CRUSADE", "title_black", 150, "gold_bright"],
					["", "", 160, "gold", "rule"], ["HOLY WAR  ·  1187", "title_bold", 30, "text"]]}},
		]}
