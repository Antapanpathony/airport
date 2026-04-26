# Simulation.gd — Autoload
# Owns all game state: grid, flights, passengers, economy, clock, airlines.
extends Node

signal news_posted(msg: String, type: String)
signal building_changed()
signal tick_completed(now_min: int)

# ── Constants ──────────────────────────────────────────────────────────────────
const GRID_SIZE: int = 120
const CELL_SIZE: float = 4.0
const MINUTES_PER_DAY: int = 1440
const STARTING_CASH: float = 50_000_000.0
const PAX_TICKET_FEE: float = 8.0
const INTL_FEE_MULT: float = 1.6
const SIM_PAX_LIMIT: int = 8000
const OUR_IATA: String = "HUB"
const SPEED_FACTORS: Array = [0, 1, 4, 16, 64]
const DESTINATIONS: Array = ["LHR","JFK","SIN","DXB","HND","CDG","LAX","SYD","FRA","AMS","ICN","BKK"]

const _FIRST_NAMES: Array = [
	"Alice","Bob","Carlos","Diana","Emma","Felix","Grace","Hiroshi","Isabella","James",
	"Kavya","Lena","Marco","Nadia","Oliver","Priya","Quinn","Rafael","Sophie","Tariq",
	"Uma","Viktor","Wendy","Xiu","Yuki","Zara","Aiden","Bianca","Chloe","Diego",
	"Elena","Finn","Gaia","Hassan","Isla","Juan","Kira","Leon","Maya","Nico",
	"Ora","Pierre","Rosa","Sam","Tina","Umar","Vera","Will","Xena","Yara",
	"Zoe","Lars","Mei","Raj","Amara"
]
const _LAST_NAMES: Array = [
	"Smith","Chen","Garcia","Johnson","Kim","Patel","Williams","Santos","Tanaka","Brown",
	"Nguyen","Kowalski","Davis","Al-Rashid","Andersson","Taylor","Singh","Martin","Park",
	"Wilson","Rossi","Thompson","Fischer","Jones","Yamamoto","Anderson","Lee","Martinez",
	"White","Harris","Johansson","Wang","Kumar","Robinson","Lewis","Walker","Hall",
	"Allen","King","Müller"
]

func _gen_name() -> String:
	return _FIRST_NAMES[randi() % _FIRST_NAMES.size()] + " " + _LAST_NAMES[randi() % _LAST_NAMES.size()]

# ── Economy ────────────────────────────────────────────────────────────────────
var cash: float = STARTING_CASH
var lifetime_pax: int = 0
var lifetime_movements: int = 0

# ── Clock ──────────────────────────────────────────────────────────────────────
var day: int = 1
var minute_of_day: int = 360  # 06:00
var speed_idx: int = 1
var _clock_acc: float = 0.0
var _last_hour: int = -1
var _last_day: int = 1

# ── Grid ───────────────────────────────────────────────────────────────────────
var buildings: Dictionary = {}   # bid -> { code, x, z, rot, w, d }
var _cells: Array = []           # [x][z] -> bid or -1
var _next_bid: int = 1

# ── Flights ───────────────────────────────────────────────────────────────────
# flight: { fid, airline_code, aircraft_code, flight_no, origin, destination,
#           is_arrival, sched_min, pax_count, phase(int), phase_ends_at,
#           phase_started_at, gate_bid, runway_bid, international, revenue }
var flights: Dictionary = {}

# ── Passengers ────────────────────────────────────────────────────────────────
# pax: { pid, flight_id, is_departing, state(int), state_ends_at,
#        satisfaction, cash_spent, international }
var passengers: Dictionary = {}

# ── Airlines ──────────────────────────────────────────────────────────────────
# { code, name, template, contract(or null), reputation, patience,
#   flights_today, flights_lifetime, pax_lifetime }
var airlines: Array = []
var pending_proposals: Array = []   # { code, contract }

# ── Satisfaction ───────────────────────────────────────────────────────────────
var airport_satisfaction: float = 0.65

# ── Flight Phase Enum (mirrors Python) ────────────────────────────────────────
enum Phase {SCHEDULED,INBOUND,APPROACH,LANDING,TAXI_IN,AT_GATE,
            TURNAROUND,BOARDING,PUSHBACK,TAXI_OUT,TAKEOFF,DEPARTED,CANCELLED,DIVERTED}

# ── Passenger State Enum ──────────────────────────────────────────────────────
enum PaxState {ARRIVING_LANDSIDE,CHECKIN,SECURITY,CONCOURSE,AT_GATE,
               BOARDED,DEPLANED,BAGGAGE,EXIT,DESPAWN}

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	_init_grid()
	_init_airlines()
	_seed_initial()

func _process(delta: float) -> void:
	if speed_idx == 0:
		return
	_clock_acc += delta * SPEED_FACTORS[speed_idx]
	while _clock_acc >= 1.0:
		_clock_acc -= 1.0
		_tick_minute()

# ─────────────────────────── GRID ────────────────────────────────────────────
func _init_grid() -> void:
	_cells = []
	for _x in range(GRID_SIZE):
		var col: Array = []
		for _z in range(GRID_SIZE):
			col.append(-1)
		_cells.append(col)

func is_clear(x: int, z: int, w: int, d: int) -> bool:
	if x < 0 or z < 0 or x + w > GRID_SIZE or z + d > GRID_SIZE:
		return false
	for ix in range(x, x + w):
		for iz in range(z, z + d):
			if _cells[ix][iz] != -1:
				return false
	return true

func place_building(code: String, x: int, z: int, rot: int = 0) -> int:
	var bd = GameData.BUILDINGS[code]
	var sz = bd["size"]
	var w: int = sz[0]; var d: int = sz[1]
	if rot == 90 or rot == 270:
		var tmp = w; w = d; d = tmp
	if not is_clear(x, z, w, d):
		return -1
	var bid: int = _next_bid
	_next_bid += 1
	buildings[bid] = {"code": code, "x": x, "z": z, "rot": rot, "w": w, "d": d}
	for ix in range(x, x + w):
		for iz in range(z, z + d):
			_cells[ix][iz] = bid
	building_changed.emit()
	return bid

func remove_building(bid: int) -> bool:
	if not buildings.has(bid):
		return false
	var pb = buildings[bid]
	for ix in range(pb.x, pb.x + pb.w):
		for iz in range(pb.z, pb.z + pb.d):
			_cells[ix][iz] = -1
	buildings.erase(bid)
	building_changed.emit()
	return true

func all_buildings_of(code: String) -> Array:
	var result = []
	for b in buildings.values():
		if b["code"] == code:
			result.append(b)
	return result

func get_building_center(pb: Dictionary) -> Vector3:
	var cx = (pb["x"] + pb["w"] * 0.5) * CELL_SIZE
	var cz = (pb["z"] + pb["d"] * 0.5) * CELL_SIZE
	return Vector3(cx, 0.0, cz)

func can_place(code: String, x: int, z: int, rot: int = 0) -> bool:
	var bd = GameData.BUILDINGS[code]
	var sz = bd["size"]
	var w: int = sz[0]; var d: int = sz[1]
	if rot == 90 or rot == 270:
		var tmp = w; w = d; d = tmp
	return is_clear(x, z, w, d) and cash >= float(bd["cost"])

func player_place(code: String, x: int, z: int, rot: int = 0) -> int:
	if not can_place(code, x, z, rot):
		return -1
	var bd = GameData.BUILDINGS[code]
	cash -= float(bd["cost"])
	var bid = place_building(code, x, z, rot)
	if bid >= 0:
		news_posted.emit("Built %s for $%s" % [bd["name"], _fmt_money(bd["cost"])], "info")
	return bid

func player_remove(bid: int) -> void:
	if not buildings.has(bid):
		return
	var bd = GameData.BUILDINGS[buildings[bid]["code"]]
	var refund = float(bd["cost"]) * 0.30
	cash += refund
	remove_building(bid)
	news_posted.emit("Demolished %s, refund %s" % [bd["name"], _fmt_money(refund)], "info")

# ─────────────────────────── CLOCK ───────────────────────────────────────────
func absolute_minute() -> int:
	return day * MINUTES_PER_DAY + minute_of_day

func cycle_speed(dir: int = 1) -> void:
	speed_idx = (speed_idx + dir) % SPEED_FACTORS.size()

func set_speed(idx: int) -> void:
	speed_idx = clampi(idx, 0, SPEED_FACTORS.size() - 1)

func hour() -> int:
	return minute_of_day / 60

func minute() -> int:
	return minute_of_day % 60

func daylight() -> float:
	var rad = (minute_of_day / 1440.0) * TAU
	return maxf(0.0, -cos(rad) * 0.8 + 0.2)

func _tick_minute() -> void:
	minute_of_day += 1
	if minute_of_day >= MINUTES_PER_DAY:
		minute_of_day = 0
		day += 1
	var now = absolute_minute()
	if _last_hour != hour():
		_last_hour = hour()
		_on_hour(now)
	if _last_day != day:
		_last_day = day
		_on_day(now)
	_update_flights(now)
	_update_passengers(now)
	tick_completed.emit(now)

# ─────────────────────────── HOURLY ──────────────────────────────────────────
func _on_hour(now: int) -> void:
	var total_upkeep = 0.0
	for b in buildings.values():
		total_upkeep += float(GameData.BUILDINGS[b["code"]]["upkeep"]) / 24.0
	cash -= total_upkeep
	for air in airlines:
		if air["contract"] != null:
			_maybe_schedule_flight(air, now)
	if randf() < 0.10:
		_maybe_propose_contract(now)
	_refresh_satisfaction()

func _on_day(now: int) -> void:
	for air in airlines:
		if air["contract"] != null:
			if day > 1 and (day - 1) % 30 == 0:
				air["contract"]["months_remaining"] -= 1
				if air["contract"]["months_remaining"] <= 0:
					news_posted.emit("%s's contract expired." % air["name"], "warn")
					air["contract"] = null
		air["reputation"] = lerp(air["reputation"], airport_satisfaction, 0.15)
		if air["contract"] != null:
			if airport_satisfaction < air["contract"]["min_satisfaction"]:
				air["patience"] -= 0.10
				if air["patience"] <= 0:
					news_posted.emit("%s terminated contract." % air["name"], "bad")
					air["contract"] = null
					air["patience"] = 0.4
			else:
				air["patience"] = minf(1.0, air["patience"] + 0.05)
		air["flights_today"] = 0
	news_posted.emit("Day %d · Cash %s" % [day, _fmt_money(cash)], "info")

# ─────────────────────────── AIRLINES & CONTRACTS ────────────────────────────
func _init_airlines() -> void:
	for tmpl in GameData.AIRLINES:
		airlines.append({
			"code": tmpl["code"], "name": tmpl["name"], "template": tmpl,
			"contract": null, "reputation": 0.5, "patience": 1.0,
			"flights_today": 0, "flights_lifetime": 0, "pax_lifetime": 0
		})

func get_airline(code: String) -> Dictionary:
	for a in airlines:
		if a["code"] == code:
			return a
	return {}

func _make_contract(air: Dictionary) -> Dictionary:
	var arch = air["template"]["archetype"]
	var slots = 2 + randi() % 10
	if arch == "legacy":
		slots = 6 + randi() % 18
	return {
		"daily_slots": slots,
		"fee_multiplier": 0.8 + randf() * 0.5,
		"fee_discount": randf() * 0.2,
		"min_satisfaction": air["template"]["pax_quality_min"],
		"months_remaining": 6 + randi() % 18
	}

func _maybe_propose_contract(now: int) -> void:
	var candidates = []
	for a in airlines:
		if a["contract"] == null:
			candidates.append(a)
	if candidates.is_empty():
		return
	var air = candidates[randi() % candidates.size()]
	if air["template"]["archetype"] == "legacy":
		if all_buildings_of("GATE_WID").is_empty() and all_buildings_of("GATE_SUP").is_empty():
			return
	elif air["template"]["archetype"] == "regional":
		if all_buildings_of("GATE_REG").is_empty() and all_buildings_of("GATE_NAR").is_empty():
			return
	var contract = _make_contract(air)
	pending_proposals.append({"code": air["code"], "contract": contract})
	news_posted.emit("%s sent a contract proposal." % air["name"], "info")

func accept_proposal(idx: int) -> bool:
	if idx < 0 or idx >= pending_proposals.size():
		return false
	var pp = pending_proposals[idx]
	pending_proposals.remove_at(idx)
	var air = get_airline(pp["code"])
	if air.is_empty():
		return false
	air["contract"] = pp["contract"]
	air["patience"] = 1.0
	news_posted.emit("Signed contract with %s." % air["name"], "good")
	return true

func reject_proposal(idx: int) -> bool:
	if idx < 0 or idx >= pending_proposals.size():
		return false
	var pp = pending_proposals[idx]
	pending_proposals.remove_at(idx)
	var air = get_airline(pp["code"])
	if not air.is_empty():
		air["reputation"] = maxf(0.0, air["reputation"] - 0.05)
		news_posted.emit("Rejected %s's proposal." % air["name"], "info")
	return true

# ─────────────────────────── FLIGHT SCHEDULING ───────────────────────────────
func _maybe_schedule_flight(air: Dictionary, now: int) -> void:
	if air["flights_today"] >= air["contract"]["daily_slots"]:
		return
	var gate_classes = {}
	for b in buildings.values():
		var code = b["code"]
		if code.begins_with("GATE_"):
			var cls_map = {"GATE_REG":"regional","GATE_NAR":"narrow","GATE_WID":"wide","GATE_SUP":"super"}
			if cls_map.has(code):
				gate_classes[cls_map[code]] = true
	if gate_classes.is_empty():
		return
	var usable = []
	var tmpl = air["template"]
	for ac_code in tmpl["fleet_pref"]:
		if not GameData.AIRCRAFT.has(ac_code):
			continue
		var ac = GameData.AIRCRAFT[ac_code]
		for gc in gate_classes:
			if GameData.gate_can_handle(gc, ac["gate_class"]):
				if not usable.has(ac_code):
					usable.append(ac_code)
	if usable.is_empty():
		return
	var ac_code = usable[randi() % usable.size()]
	var ac = GameData.AIRCRAFT[ac_code]
	var sched = now + 60 + randi() % 120
	var is_arrival = randf() < 0.5
	var dests = DESTINATIONS.duplicate()
	dests.erase(OUR_IATA)
	var dest = dests[randi() % dests.size()]
	var fid = randi_range(1000000, 9999999)
	var pax = int(ac["capacity"] * (0.6 + randf() * 0.35))
	flights[fid] = {
		"fid": fid, "airline_code": air["code"], "aircraft_code": ac_code,
		"flight_no": "%s%d" % [air["code"], 100 + randi() % 9000],
		"origin": dest if is_arrival else OUR_IATA,
		"destination": OUR_IATA if is_arrival else dest,
		"is_arrival": is_arrival, "sched_min": sched, "pax_count": pax,
		"phase": Phase.SCHEDULED, "phase_ends_at": 0, "phase_started_at": now,
		"gate_bid": -1, "runway_bid": -1,
		"international": randf() < 0.30, "revenue": 0.0
	}
	air["flights_today"] += 1
	air["flights_lifetime"] += 1

# ─────────────────────────── FLIGHT STATE MACHINE ────────────────────────────
func _update_flights(now: int) -> void:
	for fid in flights.keys():
		_advance_flight(flights[fid], now)

func _advance_flight(f: Dictionary, now: int) -> void:
	match f["phase"]:
		Phase.DEPARTED:
			if now > f["phase_ends_at"] + 60:
				flights.erase(f["fid"])
			return
		Phase.CANCELLED, Phase.DIVERTED:
			flights.erase(f["fid"])
			return

	if f["phase"] == Phase.SCHEDULED:
		if now >= f["sched_min"] - 30:
			if f["is_arrival"]:
				_set_phase(f, Phase.INBOUND, now, 20)
			else:
				var gate = _assign_gate(f)
				if gate == -1:
					_set_phase(f, Phase.CANCELLED, now, 1)
					news_posted.emit("%s cancelled — no gate." % f["flight_no"], "bad")
				else:
					_spawn_dep_pax(f, now)
					_set_phase(f, Phase.TURNAROUND, now, 30)
		return

	if now < f["phase_ends_at"]:
		return

	match f["phase"]:
		Phase.INBOUND:   _set_phase(f, Phase.APPROACH, now, 6)
		Phase.APPROACH:
			var rwys = all_buildings_of("RUNWAY")
			if rwys.is_empty():
				_set_phase(f, Phase.DIVERTED, now, 1)
				news_posted.emit("%s diverted — no runway." % f["flight_no"], "bad")
			else:
				f["runway_bid"] = _find_bid_for_building(rwys[0])
				_set_phase(f, Phase.LANDING, now, 4)
		Phase.LANDING:
			_collect_landing_fee(f)
			lifetime_movements += 1
			var gate = _assign_gate(f)
			if gate == -1:
				_set_phase(f, Phase.DIVERTED, now, 1)
				news_posted.emit("%s diverted — no gate." % f["flight_no"], "bad")
			else:
				_set_phase(f, Phase.TAXI_IN, now, 5)
		Phase.TAXI_IN:
			_set_phase(f, Phase.AT_GATE, now, 4)
			_spawn_arr_pax(f, now)
		Phase.AT_GATE:    _set_phase(f, Phase.DEPARTED, now, 1)
		Phase.TURNAROUND: _set_phase(f, Phase.BOARDING, now, maxf(15, GameData.AIRCRAFT[f["aircraft_code"]]["turnaround_min"] - 10))
		Phase.BOARDING:
			_board_pax(f, now)
			_set_phase(f, Phase.PUSHBACK, now, 3)
		Phase.PUSHBACK:
			f["gate_bid"] = -1
			_set_phase(f, Phase.TAXI_OUT, now, 6)
		Phase.TAXI_OUT:  _set_phase(f, Phase.TAKEOFF, now, 3)
		Phase.TAKEOFF:
			lifetime_movements += 1
			_collect_landing_fee(f)
			_set_phase(f, Phase.DEPARTED, now, 1)

func _set_phase(f: Dictionary, phase: int, now: int, duration: float) -> void:
	f["phase"] = phase
	f["phase_started_at"] = now
	f["phase_ends_at"] = now + int(duration)

func _find_bid_for_building(b: Dictionary) -> int:
	for bid in buildings:
		if buildings[bid] == b:
			return bid
	return -1

func _assign_gate(f: Dictionary) -> int:
	var ac = GameData.AIRCRAFT[f["aircraft_code"]]
	var needed = ac["gate_class"]
	var order = ["regional","narrow","wide","super"]
	var occupied = {}
	for fl in flights.values():
		if fl["gate_bid"] != -1 and fl["fid"] != f["fid"]:
			var ph = fl["phase"]
			if ph not in [Phase.DEPARTED, Phase.CANCELLED, Phase.PUSHBACK, Phase.TAXI_OUT, Phase.TAKEOFF]:
				occupied[fl["gate_bid"]] = true
	var start = order.find(needed)
	if start < 0: start = 0
	var gate_map = {"GATE_REG":"regional","GATE_NAR":"narrow","GATE_WID":"wide","GATE_SUP":"super"}
	for i in range(start, order.size()):
		var cls = order[i]
		for code in gate_map:
			if gate_map[code] == cls:
				for bid in buildings:
					var b = buildings[bid]
					if b["code"] == code and not occupied.has(bid):
						f["gate_bid"] = bid
						return bid
	return -1

func _collect_landing_fee(f: Dictionary) -> void:
	var air = get_airline(f["airline_code"])
	var mult = 1.0
	if not air.is_empty() and air["contract"] != null:
		mult = air["contract"]["fee_multiplier"]
	var base = float(GameData.AIRCRAFT[f["aircraft_code"]]["base_landing_fee"])
	if f["international"]:
		base *= INTL_FEE_MULT
	var amt = base * mult
	cash += amt
	f["revenue"] += amt

# ─────────────────────────── PASSENGERS ──────────────────────────────────────
func _spawn_dep_pax(f: Dictionary, now: int) -> void:
	if passengers.size() >= SIM_PAX_LIMIT:
		return
	var n = max(1, int(f["pax_count"] * 0.85))
	for _i in range(n):
		var pid = randi_range(100000, 999999)
		passengers[pid] = {
			"pid": pid,
			"display_name": _gen_name(),
			"flight_id": f["fid"],
			"flight_no": f["flight_no"],
			"origin": OUR_IATA,
			"destination": f["destination"],
			"airline_code": f["airline_code"],
			"is_departing": true,
			"state": PaxState.ARRIVING_LANDSIDE,
			"state_ends_at": now + 2 + randi() % 8,
			"satisfaction": 0.85, "cash_spent": 0.0,
			"international": f["international"]
		}

func _spawn_arr_pax(f: Dictionary, now: int) -> void:
	var n = max(1, int(f["pax_count"] * 0.70))
	for _i in range(n):
		var pid = randi_range(100000, 999999)
		passengers[pid] = {
			"pid": pid,
			"display_name": _gen_name(),
			"flight_id": f["fid"],
			"flight_no": f["flight_no"],
			"origin": f["origin"],
			"destination": OUR_IATA,
			"airline_code": f["airline_code"],
			"is_departing": false,
			"state": PaxState.DEPLANED,
			"state_ends_at": now + randi() % 4,
			"satisfaction": 0.80, "cash_spent": 0.0,
			"international": f["international"]
		}

func _board_pax(f: Dictionary, now: int) -> void:
	var loss = 0
	for p in passengers.values():
		if p["flight_id"] != f["fid"] or not p["is_departing"]:
			continue
		if p["state"] == PaxState.AT_GATE:
			p["state"] = PaxState.BOARDED
			_collect_pax_revenue(p, f)
		elif p["state"] in [PaxState.ARRIVING_LANDSIDE, PaxState.CHECKIN, PaxState.SECURITY, PaxState.CONCOURSE]:
			p["satisfaction"] = maxf(0.0, p["satisfaction"] - 0.4)
			p["state"] = PaxState.DESPAWN
			loss += 1
	if loss > 0:
		news_posted.emit("%s: %d pax missed boarding." % [f["flight_no"], loss], "warn")

func _collect_pax_revenue(p: Dictionary, f: Dictionary) -> void:
	var share = PAX_TICKET_FEE
	var air = get_airline(f["airline_code"])
	if not air.is_empty() and air["contract"] != null:
		share *= (1.0 - air["contract"]["fee_discount"] * 0.5)
	if p["international"]:
		share *= INTL_FEE_MULT
	cash += share
	if not air.is_empty():
		air["pax_lifetime"] += 1

func _update_passengers(now: int) -> void:
	var sec_count = all_buildings_of("SECURITY").size()
	var sec_active = 0
	for p in passengers.values():
		if p["state"] == PaxState.SECURITY:
			sec_active += 1
	var congestion = maxf(1.0, float(sec_active) / maxf(1.0, float(sec_count) * 3.0))
	var dep_transitions = {
		PaxState.ARRIVING_LANDSIDE: [PaxState.CHECKIN, 5, 12],
		PaxState.CHECKIN: [PaxState.SECURITY, 8, 20],
		PaxState.SECURITY: [PaxState.CONCOURSE, 10, 30],
		PaxState.CONCOURSE: [PaxState.AT_GATE, 5, 15],
	}
	var arr_transitions = {
		PaxState.DEPLANED: [PaxState.BAGGAGE, 10, 20],
		PaxState.BAGGAGE: [PaxState.EXIT, 5, 10],
	}
	for pid in passengers.keys():
		var p = passengers[pid]
		if now < p["state_ends_at"]:
			continue
		if p["state"] == PaxState.DESPAWN:
			passengers.erase(pid)
			continue
		var trans = dep_transitions if p["is_departing"] else arr_transitions
		if trans.has(p["state"]):
			var t = trans[p["state"]]
			var next_state = t[0]; var mn = t[1]; var mx = t[2]
			var mod = congestion if p["state"] == PaxState.SECURITY else 1.0
			p["state"] = next_state
			p["state_ends_at"] = now + int((mn + randi() % (mx - mn + 1)) * mod)
			if p["state"] == PaxState.SECURITY:
				p["satisfaction"] -= 0.05
			# Earn retail spend
			if p["state"] == PaxState.CONCOURSE:
				var rev = 0.0
				for b in buildings.values():
					var bd = GameData.BUILDINGS[b["code"]]
					rev += float(bd["revenue_per_pax"]) * 0.05
				cash += rev * (0.6 + randf() * 0.8)
		elif p["state"] in [PaxState.AT_GATE, PaxState.EXIT, PaxState.BOARDED]:
			p["state"] = PaxState.DESPAWN
			p["state_ends_at"] = now + 2
			lifetime_pax += 1

# ─────────────────────────── SATISFACTION ────────────────────────────────────
func _refresh_satisfaction() -> void:
	var avg = 0.65
	if not passengers.is_empty():
		var s = 0.0
		for p in passengers.values():
			s += p["satisfaction"]
		avg = s / passengers.size()
	var bonus = 0.0
	var cat_count = {}
	for b in buildings.values():
		var cat = GameData.BUILDINGS[b["code"]]["category"]
		cat_count[cat] = cat_count.get(cat, 0) + 1
		bonus += float(GameData.BUILDINGS[b["code"]]["satisfaction"]) * 0.005
	if cat_count.get("retail", 0) >= 3: bonus += 0.03
	if cat_count.get("transit", 0) >= 2: bonus += 0.04
	if all_buildings_of("TOILET").is_empty(): bonus -= 0.05
	if all_buildings_of("SECURITY").is_empty(): bonus -= 0.20
	var target = clampf(avg + bonus, 0.0, 1.0)
	airport_satisfaction = lerp(airport_satisfaction, target, 0.08)

# ─────────────────────────── SEED INITIAL AIRPORT ────────────────────────────
func _seed_initial() -> void:
	var cx = GRID_SIZE / 2; var cz = GRID_SIZE / 2
	place_building("RUNWAY",  cx - 30, cz - 18)
	place_building("TOWER",   cx - 1,  cz - 1)
	place_building("CHECKIN", cx - 8,  cz + 4)
	place_building("BAGGAGE", cx + 2,  cz + 4)
	place_building("SECURITY",cx - 2,  cz + 9)
	place_building("SECURITY",cx + 3,  cz + 9)
	place_building("CONCOURSE",cx - 6, cz + 13)
	place_building("CONCOURSE",cx - 1, cz + 13)
	place_building("CONCOURSE",cx + 4, cz + 13)
	place_building("GATE_REG",cx - 10, cz + 18)
	place_building("GATE_REG",cx - 4,  cz + 18)
	place_building("GATE_NAR",cx + 2,  cz + 18)
	place_building("GATE_NAR",cx + 9,  cz + 18)
	place_building("BUS",     cx - 3,  cz + 25)
	place_building("PARKING", cx + 6,  cz + 25)
	place_building("SHOP",    cx,       cz + 14)
	place_building("CAFE",    cx - 8,  cz + 14)
	place_building("TOILET",  cx + 3,  cz + 14)
	place_building("FUEL",    cx + 12, cz - 5)
	# Pre-sign two starter airlines
	for code in ["MR", "NV"]:
		var air = get_airline(code)
		if not air.is_empty():
			air["contract"] = _make_contract(air)
			air["reputation"] = 0.7
	news_posted.emit("Welcome to Airport Tycoon! Your new hub awaits.", "info")

# ─────────────────────────── UTILITIES ───────────────────────────────────────
func _fmt_money(amt) -> String:
	var v = float(amt)
	if v >= 1_000_000_000: return "$%.2fB" % (v / 1_000_000_000.0)
	if v >= 1_000_000: return "$%.2fM" % (v / 1_000_000.0)
	if v >= 1_000: return "$%.1fK" % (v / 1_000.0)
	return "$%d" % int(v)
func fmt_money(amt) -> String: return _fmt_money(amt)
