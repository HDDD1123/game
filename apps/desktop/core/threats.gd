extends RefCounted
## 2.1 地下城威胁时钟（交付单第三步）。
## 废墟从开局、矿井从可进入时计时；第 4 个完整月预警，第 6 月未清剿入队袭击。

const WARNING_MONTH := 4
const ATTACK_MONTH := 6
const COOLDOWN_MONTHS := 3

func default_sites() -> Dictionary:
	return {
		"ruins": {"months": 0, "cooldown": 0, "warning": false},
		"mine": {"months": 0, "cooldown": 0, "warning": false},
	}

func site_unlocked(site: String, state: Dictionary) -> bool:
	if site == "ruins":
		return true
	if site == "mine":
		return int((state.get("progress", {}) as Dictionary).get("ruins", 0)) >= 3 and int(state.get("forge", 0)) >= 1
	return false

## 每次有效月结算调用。cleared_sites: {site: true}（本月成功清剿）。
func step(state: Dictionary, cleared_sites: Dictionary) -> Dictionary:
	var sites: Dictionary = state.get("threats", {})
	var out := {"warning": [], "attack": []}
	for site in ["ruins", "mine"]:
		if not site_unlocked(site, state):
			continue
		var site_state: Dictionary = sites.get(site, {"months": 0, "cooldown": 0, "warning": false})
		if bool(cleared_sites.get(site, false)):
			site_state = {"months": 0, "cooldown": COOLDOWN_MONTHS, "warning": false}
			sites[site] = site_state
			continue
		if int(site_state.cooldown) > 0:
			site_state.cooldown = int(site_state.cooldown) - 1
			sites[site] = site_state
			continue
		site_state.months = int(site_state.months) + 1
		if int(site_state.months) >= ATTACK_MONTH:
			out.attack.append(site)
		elif int(site_state.months) == WARNING_MONTH and not bool(site_state.warning):
			site_state.warning = true
			out.warning.append(site)
		sites[site] = site_state
	state["threats"] = sites
	return out

func reset_site(state: Dictionary, site: String) -> void:
	var sites: Dictionary = state.get("threats", {})
	sites[site] = {"months": 0, "cooldown": COOLDOWN_MONTHS, "warning": false}
	state["threats"] = sites
