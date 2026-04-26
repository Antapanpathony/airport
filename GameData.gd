# GameData.gd — Autoload
# Static definitions for buildings, aircraft types, and airlines.
extends Node

# ─── BUILDING DEFINITIONS ────────────────────────────────────────────────────
# Each entry: { name, category, size=[w,d], height, cost, upkeep, capacity,
#               color, satisfaction, revenue_per_pax }

var BUILDINGS: Dictionary = {
	"RUNWAY": {
		"name": "Runway", "category": "airside",
		"size": [40, 6], "height": 0.15, "cost": 4_000_000, "upkeep": 8000,
		"capacity": 0, "color": Color(0.13, 0.13, 0.15), "satisfaction": 0.0,
		"revenue_per_pax": 0.0
	},
	"TAXIWAY": {
		"name": "Taxiway", "category": "airside",
		"size": [8, 4], "height": 0.1, "cost": 250_000, "upkeep": 500,
		"capacity": 0, "color": Color(0.22, 0.22, 0.24), "satisfaction": 0.0,
		"revenue_per_pax": 0.0
	},
	"APRON": {
		"name": "Apron", "category": "airside",
		"size": [6, 6], "height": 0.08, "cost": 180_000, "upkeep": 300,
		"capacity": 0, "color": Color(0.25, 0.25, 0.27), "satisfaction": 0.0,
		"revenue_per_pax": 0.0
	},
	"GATE_NAR": {
		"name": "Narrow-body Gate", "category": "gate",
		"size": [4, 4], "height": 5.0, "cost": 800_000, "upkeep": 2000,
		"capacity": 180, "color": Color(0.25, 0.50, 0.75), "satisfaction": 0.05,
		"revenue_per_pax": 0.0
	},
	"GATE_REG": {
		"name": "Regional Gate", "category": "gate",
		"size": [3, 3], "height": 4.0, "cost": 400_000, "upkeep": 1000,
		"capacity": 80, "color": Color(0.30, 0.55, 0.80), "satisfaction": 0.03,
		"revenue_per_pax": 0.0
	},
	"GATE_WID": {
		"name": "Wide-body Gate", "category": "gate",
		"size": [6, 5], "height": 6.0, "cost": 2_500_000, "upkeep": 5000,
		"capacity": 350, "color": Color(0.20, 0.45, 0.70), "satisfaction": 0.08,
		"revenue_per_pax": 0.0
	},
	"GATE_SUP": {
		"name": "Super Gate", "category": "gate",
		"size": [8, 6], "height": 7.0, "cost": 5_000_000, "upkeep": 9000,
		"capacity": 550, "color": Color(0.15, 0.40, 0.68), "satisfaction": 0.12,
		"revenue_per_pax": 0.0
	},
	"TOWER": {
		"name": "Control Tower", "category": "airside",
		"size": [2, 2], "height": 22.0, "cost": 3_000_000, "upkeep": 4000,
		"capacity": 0, "color": Color(0.85, 0.88, 0.92), "satisfaction": 0.10,
		"revenue_per_pax": 0.0
	},
	"TERMINAL": {
		"name": "Terminal Hall", "category": "terminal",
		"size": [10, 8], "height": 8.0, "cost": 5_000_000, "upkeep": 6000,
		"capacity": 2000, "color": Color(0.80, 0.82, 0.88), "satisfaction": 0.10,
		"revenue_per_pax": 0.0
	},
	"CHECKIN": {
		"name": "Check-in Hall", "category": "terminal",
		"size": [8, 5], "height": 5.0, "cost": 1_200_000, "upkeep": 2000,
		"capacity": 400, "color": Color(0.75, 0.78, 0.85), "satisfaction": 0.05,
		"revenue_per_pax": 0.0
	},
	"SECURITY": {
		"name": "Security Lane", "category": "terminal",
		"size": [4, 3], "height": 3.5, "cost": 600_000, "upkeep": 1500,
		"capacity": 180, "color": Color(0.60, 0.62, 0.70), "satisfaction": -0.05,
		"revenue_per_pax": 0.0
	},
	"BAGGAGE": {
		"name": "Baggage Claim", "category": "terminal",
		"size": [6, 4], "height": 4.0, "cost": 900_000, "upkeep": 1800,
		"capacity": 300, "color": Color(0.65, 0.67, 0.75), "satisfaction": 0.05,
		"revenue_per_pax": 0.0
	},
	"CONCOURSE": {
		"name": "Concourse", "category": "terminal",
		"size": [8, 4], "height": 5.0, "cost": 1_500_000, "upkeep": 2500,
		"capacity": 600, "color": Color(0.78, 0.80, 0.87), "satisfaction": 0.08,
		"revenue_per_pax": 0.0
	},
	"WALKWAY": {
		"name": "Moving Walkway", "category": "terminal",
		"size": [4, 1], "height": 0.5, "cost": 200_000, "upkeep": 400,
		"capacity": 0, "color": Color(0.65, 0.68, 0.80), "satisfaction": 0.04,
		"revenue_per_pax": 0.0
	},
	"SHOP": {
		"name": "Retail Shop", "category": "retail",
		"size": [2, 2], "height": 3.0, "cost": 300_000, "upkeep": 800,
		"capacity": 60, "color": Color(0.95, 0.85, 0.30), "satisfaction": 0.06,
		"revenue_per_pax": 12.0
	},
	"CAFE": {
		"name": "Café", "category": "retail",
		"size": [2, 2], "height": 3.0, "cost": 250_000, "upkeep": 700,
		"capacity": 80, "color": Color(0.85, 0.55, 0.25), "satisfaction": 0.07,
		"revenue_per_pax": 9.0
	},
	"REST": {
		"name": "Restaurant", "category": "retail",
		"size": [3, 3], "height": 3.5, "cost": 500_000, "upkeep": 1200,
		"capacity": 150, "color": Color(0.80, 0.45, 0.20), "satisfaction": 0.09,
		"revenue_per_pax": 18.0
	},
	"LOUNGE": {
		"name": "Business Lounge", "category": "retail",
		"size": [4, 3], "height": 3.5, "cost": 900_000, "upkeep": 2000,
		"capacity": 100, "color": Color(0.30, 0.25, 0.50), "satisfaction": 0.15,
		"revenue_per_pax": 35.0
	},
	"TOILET": {
		"name": "Restrooms", "category": "retail",
		"size": [2, 2], "height": 3.0, "cost": 120_000, "upkeep": 300,
		"capacity": 40, "color": Color(0.88, 0.90, 0.94), "satisfaction": 0.04,
		"revenue_per_pax": 0.0
	},
	"FUEL": {
		"name": "Fuel Depot", "category": "services",
		"size": [4, 3], "height": 4.0, "cost": 800_000, "upkeep": 1500,
		"capacity": 0, "color": Color(0.85, 0.78, 0.20), "satisfaction": 0.0,
		"revenue_per_pax": 0.0
	},
	"PARKING": {
		"name": "Car Park", "category": "transit",
		"size": [8, 6], "height": 1.0, "cost": 600_000, "upkeep": 1000,
		"capacity": 500, "color": Color(0.38, 0.38, 0.40), "satisfaction": 0.04,
		"revenue_per_pax": 6.0
	},
	"BUS": {
		"name": "Bus Terminal", "category": "transit",
		"size": [4, 3], "height": 3.0, "cost": 300_000, "upkeep": 600,
		"capacity": 200, "color": Color(0.28, 0.60, 0.28), "satisfaction": 0.05,
		"revenue_per_pax": 0.0
	},
	"TRAIN": {
		"name": "Rail Station", "category": "transit",
		"size": [8, 4], "height": 5.0, "cost": 4_000_000, "upkeep": 5000,
		"capacity": 1000, "color": Color(0.22, 0.35, 0.65), "satisfaction": 0.12,
		"revenue_per_pax": 0.0
	},
}

# Gate class compatibility
func gate_can_handle(gate_class: String, aircraft_class: String) -> bool:
	var hierarchy = {"regional": 0, "narrow": 1, "wide": 2, "super": 3}
	var gate_lv = hierarchy.get(gate_class, 0)
	var ac_lv = hierarchy.get(aircraft_class, 0)
	return gate_lv >= ac_lv

# ─── AIRCRAFT TYPES ───────────────────────────────────────────────────────────
var AIRCRAFT: Dictionary = {
	"ATR42":   {"name":"ATR 42","gate_class":"regional","capacity":48, "length_m":22.7,"wingspan_m":24.6,"turnaround_min":25,"base_landing_fee":800},
	"ATR72":   {"name":"ATR 72","gate_class":"regional","capacity":70, "length_m":27.2,"wingspan_m":27.1,"turnaround_min":30,"base_landing_fee":1000},
	"E175":    {"name":"E-175","gate_class":"narrow","capacity":76,   "length_m":31.7,"wingspan_m":28.7,"turnaround_min":30,"base_landing_fee":1200},
	"A220":    {"name":"A220-300","gate_class":"narrow","capacity":130,"length_m":38.7,"wingspan_m":35.1,"turnaround_min":40,"base_landing_fee":2000},
	"B737":    {"name":"B737-800","gate_class":"narrow","capacity":162,"length_m":39.5,"wingspan_m":35.8,"turnaround_min":45,"base_landing_fee":2500},
	"A320":    {"name":"A320neo","gate_class":"narrow","capacity":165, "length_m":37.6,"wingspan_m":35.8,"turnaround_min":45,"base_landing_fee":2500},
	"B787":    {"name":"B787-9","gate_class":"wide","capacity":296,   "length_m":62.8,"wingspan_m":60.1,"turnaround_min":75,"base_landing_fee":6000},
	"A330":    {"name":"A330-300","gate_class":"wide","capacity":300, "length_m":63.7,"wingspan_m":60.3,"turnaround_min":75,"base_landing_fee":6000},
	"B777":    {"name":"B777-300ER","gate_class":"wide","capacity":396,"length_m":73.9,"wingspan_m":64.8,"turnaround_min":90,"base_landing_fee":8000},
	"A380":    {"name":"A380-800","gate_class":"super","capacity":555, "length_m":72.7,"wingspan_m":79.8,"turnaround_min":110,"base_landing_fee":14000},
}

# ─── AIRLINE TEMPLATES ────────────────────────────────────────────────────────
var AIRLINES: Array = [
	{"code":"MR","name":"Meridian Express","archetype":"low_cost","color":Color(0.0,0.55,0.85,1),
	 "fleet_pref":["B737","A320"],"pax_quality_min":0.50},
	{"code":"NV","name":"NovaAir","archetype":"low_cost","color":Color(0.95,0.30,0.15,1),
	 "fleet_pref":["A220","E175","B737"],"pax_quality_min":0.45},
	{"code":"SB","name":"Sunburst Airways","archetype":"regional","color":Color(0.98,0.75,0.10,1),
	 "fleet_pref":["ATR72","ATR42","E175"],"pax_quality_min":0.55},
	{"code":"AT","name":"Atlas Continental","archetype":"legacy","color":Color(0.20,0.22,0.35,1),
	 "fleet_pref":["A330","B787","B737"],"pax_quality_min":0.65},
	{"code":"PW","name":"Pacific Wings","archetype":"legacy","color":Color(0.10,0.58,0.42,1),
	 "fleet_pref":["B777","A380","A330"],"pax_quality_min":0.70},
	{"code":"SS","name":"SkyShuttle","archetype":"regional","color":Color(0.75,0.25,0.75,1),
	 "fleet_pref":["ATR42","ATR72"],"pax_quality_min":0.50},
]
