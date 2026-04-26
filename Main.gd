# Main.gd — attached to the root Node3D in Main.tscn
# Handles: 3D world rendering, RTS camera, build mode, keyboard shortcuts
extends Node3D

const BUILD_PALETTE: Array = [
	"RUNWAY","TAXIWAY","APRON","GATE_NAR","GATE_REG","GATE_WID","GATE_SUP",
	"TERMINAL","CHECKIN","SECURITY","BAGGAGE","CONCOURSE","WALKWAY",
	"SHOP","CAFE","REST","LOUNGE","TOILET","FUEL","PARKING","BUS","TRAIN","TOWER"
]

# ── Scene nodes ───────────────────────────────────────────────────────────────
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun: DirectionalLight3D   = $Sun
@onready var cam_rig: Node3D           = $CameraRig
@onready var cam: Camera3D             = $CameraRig/Camera3D
@onready var ground: MeshInstance3D    = $Ground
@onready var buildings_root: Node3D    = $BuildingsRoot
@onready var aircraft_root: Node3D     = $AircraftRoot
@onready var hud: CanvasLayer          = $HUD

# ── Building visuals ──────────────────────────────────────────────────────────
var _building_nodes: Dictionary = {}   # bid -> Node3D

# ── Camera ────────────────────────────────────────────────────────────────────
var _cam_target: Vector3
var _cam_zoom: float = 80.0
const CAM_ZOOM_MIN: float = 12.0
const CAM_ZOOM_MAX: float = 320.0
const CAM_PAN_SPEED: float = 60.0
const CAM_ROT_SPEED: float = 90.0

# ── Build mode ────────────────────────────────────────────────────────────────
var _build_active: bool = false
var _build_code: String = ""
var _build_rot: int = 0
var _ghost: Node3D = null
var _demolish_mode: bool = false

# ── Panels ────────────────────────────────────────────────────────────────────
var _panel_open: String = ""
var _panel_refresh_timer: float = 0.0

# ── Camera follow ───────────────────────────────────────────────────────────
var _follow_mode: bool = false
var _lbl_follow: Label = null

# ── Help Overlay ──────────────────────────────────────────────────────────────
var _help_panel: Panel = null

# ── News ticker ───────────────────────────────────────────────────────────────
var _news_queue: Array = []
var _news_timer: float = 0.0

# ── Aircraft visuals ───────────────────────────────────────────────────────────
var _aircraft_nodes: Dictionary = {}   # fid -> Node3D

# ── Passenger agents (individually simulated) ────────────────────────────────
var _pax_nodes: Dictionary = {}        # pid -> Node3D (visual agent)
var _pax_cur_pos: Dictionary = {}      # pid -> Vector3 (current lerped pos)
var _pax_target: Dictionary = {}       # pid -> Vector3 (walking destination)
var _pax_prev_state: Dictionary = {}   # pid -> state int (detect transitions)
const PAX_RENDER_LIMIT: int = 500      # max individual agents rendered
const PAX_WALK_SPEED: float = 5.0      # visual m/s at 1x speed

# ── Passenger info card ──────────────────────────────────────────────────────
var _info_panel: Panel = null
var _info_labels: Array = []           # Array of Label inside info_panel
var _selected_pid: int = -1

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	var sz = Simulation.GRID_SIZE * Simulation.CELL_SIZE
	_cam_target = Vector3(sz * 0.5, 0.0, sz * 0.5)
	cam_rig.position = _cam_target
	_apply_zoom()

	# Ground plane
	var gm = PlaneMesh.new()
	gm.size = Vector2(sz, sz)
	ground.mesh = gm
	ground.position = Vector3(sz * 0.5, 0.0, sz * 0.5)
	var gmat = StandardMaterial3D.new()
	gmat.albedo_color = Color(0.37, 0.50, 0.29)
	ground.material_override = gmat

	# Env / sky
	var env = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky = Sky.new()
	var sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color    = Color(0.22, 0.44, 0.78)
	sky_mat.sky_horizon_color = Color(0.70, 0.82, 0.95)
	sky_mat.ground_bottom_color = Color(0.22, 0.22, 0.20)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	world_env.environment = env

	# Sun
	sun.light_color = Color(1.0, 0.96, 0.86)
	sun.light_energy = 1.6
	sun.rotation_degrees = Vector3(-50, -30, 0)

	# Connect signals
	Simulation.building_changed.connect(_on_buildings_changed)
	Simulation.news_posted.connect(_on_news_posted)
	Simulation.tick_completed.connect(_on_tick)

	# Build initial visuals
	_sync_all_buildings()
	_init_pax_info_panel()

	# Init HUD
	_init_hud()

# ─────────────────────────── FRAME ───────────────────────────────────────────
func _process(delta: float) -> void:
	_update_camera(delta)
	_update_ghost()
	_update_news_ticker(delta)
	_update_hud()
	_update_lighting()
	_sync_aircraft()
	_sync_passengers(delta)
	_update_info_card()
	# Live-refresh open panels every second
	_panel_refresh_timer -= delta
	if _panel_refresh_timer <= 0.0:
		_panel_refresh_timer = 1.0
		if _panel_open == "flights":   _refresh_flights_panel()
		elif _panel_open == "airlines": _refresh_airlines_panel()
		elif _panel_open == "proposals": _refresh_proposals_panel()

# ─────────────────────────── CAMERA ──────────────────────────────────────────
func _apply_zoom() -> void:
	cam.position = Vector3(0.0, _cam_zoom, _cam_zoom * 0.65)
	cam.rotation_degrees = Vector3(-57.0, 0.0, 0.0)

func _update_camera(delta: float) -> void:
	# Follow mode: lock camera on selected passenger
	if _follow_mode and _selected_pid >= 0:
		var ppos = _pax_cur_pos.get(_selected_pid, Vector3.INF)
		if ppos != Vector3.INF:
			_cam_target = ppos
		else:
			_follow_mode = false
			_update_follow_label()
		cam_rig.position = cam_rig.position.lerp(_cam_target, minf(1.0, delta * 6.0))
		return

	var pan = Vector3.ZERO
	if Input.is_action_pressed("ui_up")    or Input.is_key_pressed(KEY_W): pan += -cam_rig.basis.z
	if Input.is_action_pressed("ui_down")  or Input.is_key_pressed(KEY_S): pan +=  cam_rig.basis.z
	if Input.is_action_pressed("ui_left")  or Input.is_key_pressed(KEY_A): pan += -cam_rig.basis.x
	if Input.is_action_pressed("ui_right") or Input.is_key_pressed(KEY_D): pan +=  cam_rig.basis.x
	if Input.is_key_pressed(KEY_Q): cam_rig.rotate_y( deg_to_rad(CAM_ROT_SPEED) * delta)
	if Input.is_key_pressed(KEY_E): cam_rig.rotate_y(-deg_to_rad(CAM_ROT_SPEED) * delta)
	if pan.length() > 0.0:
		_follow_mode = false
		_update_follow_label()
		_cam_target += pan.normalized() * CAM_PAN_SPEED * (_cam_zoom / 80.0) * delta
	cam_rig.position = cam_rig.position.lerp(_cam_target, minf(1.0, delta * 10.0))

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_cam_zoom = clampf(_cam_zoom - 8.0, CAM_ZOOM_MIN, CAM_ZOOM_MAX)
			_apply_zoom()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_cam_zoom = clampf(_cam_zoom + 8.0, CAM_ZOOM_MIN, CAM_ZOOM_MAX)
			_apply_zoom()
		elif event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_handle_click()
	if event is InputEventKey and event.pressed:
		_handle_key(event)

func _handle_key(event: InputEventKey) -> void:
	match event.keycode:
		KEY_B:
			_toggle_panel("build")
		KEY_F:
			if _selected_pid >= 0:
				_follow_mode = !_follow_mode
				if _follow_mode and _cam_zoom > 40.0:
					_cam_zoom = 40.0  # zoom in to passenger level
					_apply_zoom()
				_update_follow_label()
			else:
				_toggle_panel("flights")
		KEY_A:
			_toggle_panel("airlines")
		KEY_P:
			_toggle_panel("proposals")
		KEY_D:
			_demolish_mode = !_demolish_mode
			_build_active = false
			_clear_ghost()
			_update_status_label()
		KEY_R:
			if _build_active:
				_build_rot = (_build_rot + 90) % 360
		KEY_TAB:
			Simulation.cycle_speed()
			_update_status_label()
		KEY_SPACE:
			Simulation.set_speed(0 if Simulation.speed_idx > 0 else 1)
			_update_status_label()
		KEY_ESCAPE:
			_follow_mode = false
			_update_follow_label()
			_selected_pid = -1
			_info_panel.visible = false
			_build_active = false
			_demolish_mode = false
			_clear_ghost()
			_close_panels()
		KEY_H:
			_toggle_panel("help")

# ─────────────────────────── BUILDING RENDERING ──────────────────────────────
func _on_buildings_changed() -> void:
	_sync_all_buildings()

func _sync_all_buildings() -> void:
	# Remove visuals for deleted buildings
	for bid in _building_nodes.keys():
		if not Simulation.buildings.has(bid):
			_building_nodes[bid].queue_free()
			_building_nodes.erase(bid)
	# Add visuals for new buildings
	for bid in Simulation.buildings:
		if not _building_nodes.has(bid):
			_building_nodes[bid] = _make_building_node(Simulation.buildings[bid])
			buildings_root.add_child(_building_nodes[bid])

func _make_building_node(pb: Dictionary) -> Node3D:
	var bd = GameData.BUILDINGS[pb["code"]]
	var root = Node3D.new()
	var cx = (pb["x"] + pb["w"] * 0.5) * Simulation.CELL_SIZE
	var cz = (pb["z"] + pb["d"] * 0.5) * Simulation.CELL_SIZE
	var h = float(bd["height"])
	root.position = Vector3(cx, h * 0.5, cz)

	var mi = MeshInstance3D.new()
	var mesh = BoxMesh.new()
	mesh.size = Vector3(pb["w"] * Simulation.CELL_SIZE * 0.94,
	                    h,
	                    pb["d"] * Simulation.CELL_SIZE * 0.94)
	mi.mesh = mesh
	var mat = StandardMaterial3D.new()
	mat.albedo_color = bd["color"]
	mi.material_override = mat
	root.add_child(mi)

	# Special accent geometry
	match pb["code"]:
		"RUNWAY":
			root.position.y = 0.08
			_add_accent(root, Color(0.96, 0.94, 0.31),
			            Vector3(pb["w"] * Simulation.CELL_SIZE * 0.90, 0.05, 0.25),
			            Vector3(0.0, 0.06, 0.0))
		"TOWER":
			_add_accent(root, Color(0.86, 0.10, 0.10),
			            Vector3(0.5, 0.5, 0.5),
			            Vector3(0, h * 0.5 + 0.3, 0))
		"GATE_NAR", "GATE_REG", "GATE_WID", "GATE_SUP":
			_add_accent(root, Color(1.0, 0.86, 0.24),
			            Vector3(pb["w"] * Simulation.CELL_SIZE * 0.65, 0.1, 0.18),
			            Vector3(0, -h * 0.5 + 0.06, pb["d"] * Simulation.CELL_SIZE * 0.47))

	return root

func _add_accent(parent: Node3D, col: Color, size: Vector3, offset: Vector3) -> void:
	var mi = MeshInstance3D.new()
	var mesh = BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	var mat = StandardMaterial3D.new()
	mat.albedo_color = col
	mi.material_override = mat
	mi.position = offset
	parent.add_child(mi)

# ─────────────────────────── BUILD MODE ──────────────────────────────────────
func start_build(code: String) -> void:
	_build_code = code
	_build_active = true
	_demolish_mode = false
	_build_rot = 0
	_update_status_label()

func _clear_ghost() -> void:
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null

func _update_ghost() -> void:
	if not _build_active or _build_code.is_empty():
		_clear_ghost()
		return
	var world_pos = _get_cursor_world_pos()
	if world_pos == Vector3.INF:
		return
	var gx = int(world_pos.x / Simulation.CELL_SIZE)
	var gz = int(world_pos.z / Simulation.CELL_SIZE)
	var bd = GameData.BUILDINGS[_build_code]
	var sz = bd["size"]
	var w = sz[0]; var d = sz[1]
	if _build_rot == 90 or _build_rot == 270:
		var tmp = w; w = d; d = tmp
	var ok = Simulation.is_clear(gx, gz, w, d) and Simulation.cash >= float(bd["cost"])
	if _ghost == null:
		_ghost = Node3D.new()
		var mi = MeshInstance3D.new()
		var mesh = BoxMesh.new()
		mesh.size = Vector3(w * Simulation.CELL_SIZE * 0.94, float(bd["height"]), d * Simulation.CELL_SIZE * 0.94)
		mi.mesh = mesh
		var mat = StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(0.3, 1.0, 0.3, 0.5) if ok else Color(1.0, 0.3, 0.3, 0.5)
		mi.material_override = mat
		_ghost.add_child(mi)
		add_child(_ghost)
	var h = float(bd["height"])
	_ghost.position = Vector3(
		(gx + w * 0.5) * Simulation.CELL_SIZE,
		h * 0.5,
		(gz + d * 0.5) * Simulation.CELL_SIZE
	)
	var ghost_mat = _ghost.get_child(0).material_override
	ghost_mat.albedo_color = Color(0.3, 1.0, 0.3, 0.5) if ok else Color(1.0, 0.3, 0.3, 0.5)

func _get_cursor_world_pos() -> Vector3:
	var mouse = get_viewport().get_mouse_position()
	var ray_from = cam.project_ray_origin(mouse)
	var ray_dir  = cam.project_ray_normal(mouse)
	if abs(ray_dir.y) < 0.001:
		return Vector3.INF
	var t = -ray_from.y / ray_dir.y
	if t < 0.0:
		return Vector3.INF
	return ray_from + ray_dir * t

func _handle_click() -> void:
	var world_pos = _get_cursor_world_pos()
	if world_pos == Vector3.INF:
		return
	var gx = int(world_pos.x / Simulation.CELL_SIZE)
	var gz = int(world_pos.z / Simulation.CELL_SIZE)
	# Passenger click takes priority
	if not _build_active and not _demolish_mode:
		if _handle_pax_click(world_pos):
			return
	if _demolish_mode:
		# find building at this cell
		if gx >= 0 and gz >= 0 and gx < Simulation.GRID_SIZE and gz < Simulation.GRID_SIZE:
			var bid = Simulation._cells[gx][gz]
			if bid != -1:
				Simulation.player_remove(bid)
		return
	if _build_active and not _build_code.is_empty():
		var bid = Simulation.player_place(_build_code, gx, gz, _build_rot)
		if bid >= 0:
			pass  # visual update via signal
# ─────────────────────────── AIRCRAFT RENDERING ──────────────────────────────
func _sync_aircraft() -> void:
	var now = Simulation.absolute_minute()
	var visible_phases = [
		Simulation.Phase.INBOUND, Simulation.Phase.APPROACH, Simulation.Phase.LANDING,
		Simulation.Phase.TAXI_IN, Simulation.Phase.AT_GATE, Simulation.Phase.TURNAROUND,
		Simulation.Phase.BOARDING, Simulation.Phase.PUSHBACK,
		Simulation.Phase.TAXI_OUT, Simulation.Phase.TAKEOFF
	]
	# Remove aircraft for gone flights
	for fid in _aircraft_nodes.keys():
		if not Simulation.flights.has(fid) or Simulation.flights[fid]["phase"] not in visible_phases:
			_aircraft_nodes[fid].queue_free()
			_aircraft_nodes.erase(fid)
	# Add / update
	for fid in Simulation.flights:
		var f = Simulation.flights[fid]
		if f["phase"] not in visible_phases:
			continue
		if not _aircraft_nodes.has(fid):
			_aircraft_nodes[fid] = _make_aircraft_node(f)
			aircraft_root.add_child(_aircraft_nodes[fid])
		_position_aircraft(_aircraft_nodes[fid], f, now)

func _make_aircraft_node(f: Dictionary) -> Node3D:
	var air = Simulation.get_airline(f["airline_code"])
	var col = air["template"]["color"] if not air.is_empty() else Color.WHITE
	var ac = GameData.AIRCRAFT[f["aircraft_code"]]
	var L: float = ac["length_m"]
	var W: float = ac["wingspan_m"]
	var root = Node3D.new()
	# Fuselage
	var body = MeshInstance3D.new()
	var bm = BoxMesh.new()
	bm.size = Vector3(L * 0.75, L * 0.08, L * 0.10)
	body.mesh = bm
	var bmat = StandardMaterial3D.new()
	bmat.albedo_color = col
	body.material_override = bmat
	root.add_child(body)
	# Wings
	var wing = MeshInstance3D.new()
	var wm = BoxMesh.new()
	wm.size = Vector3(W * 0.85, 0.5, L * 0.13)
	wing.mesh = wm
	var wmat = StandardMaterial3D.new()
	wmat.albedo_color = Color(0.88, 0.88, 0.90)
	wing.material_override = wmat
	wing.position = Vector3(0, 0, 0)
	root.add_child(wing)
	# Tail fin
	var tail = MeshInstance3D.new()
	var tm = BoxMesh.new()
	tm.size = Vector3(L * 0.04, L * 0.12, L * 0.07)
	tail.mesh = tm
	var tmat = StandardMaterial3D.new()
	tmat.albedo_color = col
	tail.material_override = tmat
	tail.position = Vector3(-L * 0.32, L * 0.06, 0)
	root.add_child(tail)
	return root

func _position_aircraft(node: Node3D, f: Dictionary, now: int) -> void:
	var rwy = _get_runway_endpoints()
	var gate_pos: Vector3 = Vector3.INF
	if f["gate_bid"] > 0:
		gate_pos = _get_gate_pos(f["gate_bid"])
	if rwy.is_empty():
		node.visible = false
		return
	node.visible = true
	var rA: Vector3 = rwy[0]; var rB: Vector3 = rwy[1]
	var dur = maxf(1.0, float(f["phase_ends_at"] - f["phase_started_at"]))
	var prog: float = clampf(float(now - f["phase_started_at"]) / dur, 0.0, 1.0)
	match f["phase"]:
		Simulation.Phase.INBOUND:
			node.position = Vector3(rB.x + 400.0 * (1.0 - prog), 80.0 - 60.0 * prog, rB.z + 200.0 * (1.0 - prog))
			node.rotation_degrees = Vector3(0, 225, 0)
		Simulation.Phase.APPROACH:
			node.position = Vector3(rB.x + 200.0 * (1.0 - prog), maxf(2.0, 40.0 * (1.0 - prog)), rB.z)
			node.rotation_degrees = Vector3(-8.0 * (1.0 - prog), 270, 0)
		Simulation.Phase.LANDING:
			var x = lerpf(rB.x, rA.x, prog)
			node.position = Vector3(x, 0.8, rA.z)
			node.rotation_degrees = Vector3(0, 270, 0)
		Simulation.Phase.TAXI_IN:
			if gate_pos == Vector3.INF:
				node.position = rA
			else:
				node.position = rA.lerp(gate_pos, prog)
			node.rotation_degrees = Vector3(0, 90, 0)
		Simulation.Phase.AT_GATE, Simulation.Phase.TURNAROUND, Simulation.Phase.BOARDING:
			if gate_pos == Vector3.INF:
				node.visible = false; return
			node.position = gate_pos
			node.rotation_degrees = Vector3(0, 0, 0)
		Simulation.Phase.PUSHBACK:
			if gate_pos == Vector3.INF:
				node.visible = false; return
			var pb_dest = gate_pos + Vector3(0, 0, -10.0)
			node.position = gate_pos.lerp(pb_dest, prog)
			node.rotation_degrees = Vector3(0, 0, 0)
		Simulation.Phase.TAXI_OUT:
			var taxi_start = gate_pos if gate_pos != Vector3.INF else rA
			node.position = taxi_start.lerp(rA, prog)
			node.rotation_degrees = Vector3(0, 90, 0)
		Simulation.Phase.TAKEOFF:
			var x = lerpf(rA.x, rB.x, prog)
			var y = maxf(0.8, 20.0 * maxf(0.0, prog - 0.5) * 2.0)
			node.position = Vector3(x, y, rA.z)
			node.rotation_degrees = Vector3(-20.0 * maxf(0.0, prog - 0.5), 90, 0)
		_:
			node.visible = false

func _get_runway_endpoints() -> Array:
	for b in Simulation.buildings.values():
		if b["code"] == "RUNWAY":
			var x0 = b["x"] * Simulation.CELL_SIZE
			var x1 = (b["x"] + b["w"]) * Simulation.CELL_SIZE
			var zc = (b["z"] + b["d"] * 0.5) * Simulation.CELL_SIZE
			return [Vector3(x0, 0.8, zc), Vector3(x1, 0.8, zc)]
	return []

func _get_gate_pos(gate_bid: int) -> Vector3:
	if not Simulation.buildings.has(gate_bid):
		return Vector3.INF
	var pb = Simulation.buildings[gate_bid]
	var cx = (pb["x"] + pb["w"] * 0.5) * Simulation.CELL_SIZE
	var cz = (pb["z"] + pb["d"] * 0.5) * Simulation.CELL_SIZE
	return Vector3(cx, 0.8, cz - 8.0)

# ─────────────────────────── PASSENGER AGENTS ────────────────────────────────
func _sync_passengers(delta: float) -> void:
	var pids = Simulation.passengers.keys()
	# Remove nodes for despawned passengers
	for pid in _pax_nodes.keys():
		if not Simulation.passengers.has(pid):
			_pax_nodes[pid].queue_free()
			_pax_nodes.erase(pid)
			_pax_cur_pos.erase(pid)
			_pax_target.erase(pid)
			_pax_prev_state.erase(pid)
			if _selected_pid == pid:
				_selected_pid = -1
				_info_panel.visible = false

	# Add and update agents
	var shown = 0
	for pid in pids:
		var p = Simulation.passengers[pid]
		if p["state"] in [Simulation.PaxState.BOARDED, Simulation.PaxState.DESPAWN]:
			continue
		if shown >= PAX_RENDER_LIMIT:
			break
		shown += 1

		# Create node if new
		if not _pax_nodes.has(pid):
			var node = _make_pax_node(p)
			add_child(node)
			_pax_nodes[pid] = node
			var tgt = _pax_target_pos(p)
			_pax_cur_pos[pid] = tgt
			_pax_target[pid] = tgt
			node.position = tgt
			_pax_prev_state[pid] = p["state"]

		# On state change, assign new target
		if _pax_prev_state.get(pid, -1) != p["state"]:
			_pax_prev_state[pid] = p["state"]
			_pax_target[pid] = _pax_target_pos(p)

		# Smoothly walk toward target
		var spd = PAX_WALK_SPEED * Simulation.SPEED_FACTORS[Simulation.speed_idx]
		var cur = _pax_cur_pos[pid]
		var tgt = _pax_target[pid]
		var step = spd * delta
		if cur.distance_to(tgt) <= step:
			cur = tgt
		else:
			cur = cur.move_toward(tgt, step)
		_pax_cur_pos[pid] = cur
		_pax_nodes[pid].position = cur

		# Update name label visibility based on zoom
		var lbl3d = _pax_nodes[pid].get_node_or_null("Name")
		if lbl3d:
			lbl3d.visible = (_cam_zoom < 50.0)

		# Highlight selected
		var is_sel = (pid == _selected_pid)
		var body = _pax_nodes[pid].get_node_or_null("Body")
		if body:
			var mat = body.material_override
			if is_sel:
				mat.albedo_color = Color(1.0, 0.95, 0.0)  # gold highlight
			else:
				mat.albedo_color = _pax_color(p)

func _make_pax_node(p: Dictionary) -> Node3D:
	var root = Node3D.new()

	# Body (cylinder)
	var body = MeshInstance3D.new()
	body.name = "Body"
	var cyl = CylinderMesh.new()
	cyl.top_radius = 0.22; cyl.bottom_radius = 0.24; cyl.height = 0.9
	body.mesh = cyl
	var bmat = StandardMaterial3D.new()
	bmat.albedo_color = _pax_color(p)
	body.material_override = bmat
	body.position = Vector3(0, 0.45, 0)
	root.add_child(body)

	# Head (sphere)
	var head = MeshInstance3D.new()
	head.name = "Head"
	var sph = SphereMesh.new()
	sph.radius = 0.22; sph.height = 0.44
	head.mesh = sph
	var hmat = StandardMaterial3D.new()
	hmat.albedo_color = Color(0.92, 0.78, 0.62)
	head.material_override = hmat
	head.position = Vector3(0, 1.08, 0)
	root.add_child(head)

	# Luggage dot (small box at feet)
	var bag = MeshInstance3D.new()
	var bm = BoxMesh.new()
	bm.size = Vector3(0.15, 0.25, 0.1)
	bag.mesh = bm
	var bagmat = StandardMaterial3D.new()
	bagmat.albedo_color = Color(0.55, 0.45, 0.30)
	bag.material_override = bagmat
	bag.position = Vector3(0.28, 0.12, 0)
	root.add_child(bag)

	# Name label (visible when zoomed in)
	var lbl = Label3D.new()
	lbl.name = "Name"
	lbl.text = p.get("display_name", "?")
	lbl.font_size = 18
	lbl.pixel_size = 0.005
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.modulate = Color(1.0, 1.0, 1.0, 0.9)
	lbl.position = Vector3(0, 1.55, 0)
	lbl.visible = false
	root.add_child(lbl)

	return root

func _pax_color(p: Dictionary) -> Color:
	var sat = p.get("satisfaction", 0.8)
	var air_col = Color(0.55, 0.65, 0.80)  # default blue-grey
	var ac = p.get("airline_code", "")
	if ac != "":
		var air = Simulation.get_airline(ac)
		if not air.is_empty():
			air_col = air["template"]["color"]
	# Tint toward red if unhappy
	if sat < 0.5:
		return air_col.lerp(Color(0.90, 0.20, 0.20), (0.5 - sat) * 1.5)
	return air_col

func _pax_target_pos(p: Dictionary) -> Vector3:
	var state_to_codes = {
		Simulation.PaxState.ARRIVING_LANDSIDE: ["BUS", "PARKING", "TRAIN"],
		Simulation.PaxState.CHECKIN:           ["CHECKIN"],
		Simulation.PaxState.SECURITY:          ["SECURITY"],
		Simulation.PaxState.CONCOURSE:         ["CONCOURSE", "SHOP", "CAFE", "REST", "LOUNGE", "TOILET"],
		Simulation.PaxState.AT_GATE:           ["GATE_REG", "GATE_NAR", "GATE_WID", "GATE_SUP"],
		Simulation.PaxState.DEPLANED:          ["GATE_REG", "GATE_NAR", "GATE_WID", "GATE_SUP"],
		Simulation.PaxState.BAGGAGE:           ["BAGGAGE"],
		Simulation.PaxState.EXIT:              ["BUS", "PARKING", "TRAIN"],
	}
	# Try to use actual gate if known
	if p["state"] == Simulation.PaxState.AT_GATE and p.get("flight_id", 0) > 0:
		var f = Simulation.flights.get(p["flight_id"], {})
		if not f.is_empty() and f.get("gate_bid", -1) > 0:
			var gp = _get_gate_pos(f["gate_bid"])
			if gp != Vector3.INF:
				var pid = p["pid"]
				return gp + Vector3(fmod(pid * 0.13, 6.0) - 3.0, 0.0, fmod(pid * 0.29, 4.0) - 2.0)

	var codes = state_to_codes.get(p["state"], [])
	var candidates: Array = []
	for c in codes:
		for b in Simulation.buildings.values():
			if b["code"] == c:
				candidates.append(b)
	if candidates.is_empty():
		return _pax_cur_pos.get(p["pid"], Vector3(240, 1.0, 240))
	var pid = p["pid"]
	var pb = candidates[pid % candidates.size()]
	var cx = (pb["x"] + pb["w"] * 0.5) * Simulation.CELL_SIZE
	var cz = (pb["z"] + pb["d"] * 0.5) * Simulation.CELL_SIZE
	# Spread within building footprint
	var offx = (fmod(pid * 0.19, 1.0) - 0.5) * pb["w"] * Simulation.CELL_SIZE * 0.75
	var offz = (fmod(pid * 0.37, 1.0) - 0.5) * pb["d"] * Simulation.CELL_SIZE * 0.75
	return Vector3(cx + offx, 1.0, cz + offz)

# ─────────────────────────── PASSENGER INFO CARD ──────────────────────────────
func _init_pax_info_panel() -> void:
	_info_panel = Panel.new()
	_info_panel.size = Vector2(280, 210)
	_info_panel.position = Vector2(12, 55)
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.14, 0.95)
	style.border_color = Color(0.35, 0.70, 1.0, 0.90)
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	_info_panel.add_theme_stylebox_override("panel", style)
	_info_panel.visible = false
	# Labels
	for i in range(9):
		var l = Label.new()
		l.position = Vector2(12, 12 + i * 22)
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", Color.WHITE)
		_info_panel.add_child(l)
		_info_labels.append(l)
	# Close button
	var close = Button.new()
	close.text = "✕"
	close.position = Vector2(250, 6)
	close.size = Vector2(24, 22)
	close.pressed.connect(func():
		_selected_pid = -1
		_info_panel.visible = false)
	_info_panel.add_child(close)
	hud.add_child(_info_panel)

func _handle_pax_click(world_pos: Vector3) -> bool:
	if _pax_cur_pos.is_empty():
		return false
	var best_pid = -1
	var best_dist = 4.0
	for pid in _pax_cur_pos:
		var d = world_pos.distance_to(_pax_cur_pos[pid])
		if d < best_dist:
			best_dist = d
			best_pid = pid
	if best_pid < 0:
		return false
	_selected_pid = best_pid
	_update_info_card()
	_info_panel.visible = true
	return true

func _update_info_card() -> void:
	if _selected_pid < 0 or not _info_panel.visible:
		return
	var p = Simulation.passengers.get(_selected_pid, {})
	if p.is_empty():
		_info_panel.visible = false
		_selected_pid = -1
		return
	var state_names = ["Arriving","Check-In","Security","Concourse","At Gate",
	                   "Boarded","Deplaned","Baggage","Exiting","Leaving"]
	var sat = p.get("satisfaction", 0.8)
	var sat_emoji = "😊" if sat > 0.75 else ("😐" if sat > 0.45 else "😠")
	var is_dep = p.get("is_departing", true)
	var airline_name = ""
	var air = Simulation.get_airline(p.get("airline_code", ""))
	if not air.is_empty():
		airline_name = air["name"]
	var f = Simulation.flights.get(p.get("flight_id", 0), {})
	var gate_txt = "Unassigned"
	if not f.is_empty() and f.get("gate_bid", -1) > 0 and Simulation.buildings.has(f["gate_bid"]):
		var gb = Simulation.buildings[f["gate_bid"]]
		gate_txt = GameData.BUILDINGS[gb["code"]]["name"]
	var lines = [
		"👤  " + p.get("display_name", "Unknown"),
		"✈️  " + p.get("flight_no", "—") + "  (" + airline_name + ")",
		"🗺️  " + p.get("origin", "?") + " → " + p.get("destination", "?"),
		"🚩  " + ("Departing" if is_dep else "Arriving"),
		"📍  " + state_names[min(p.get("state", 0), state_names.size()-1)],
		"🚪  Gate: " + gate_txt,
		 sat_emoji + "  Satisfaction: %.0f%%" % (sat * 100.0),
		"💸  Spent: $%.0f" % p.get("cash_spent", 0.0),
		("🌐 International" if p.get("international", false) else "🏠 Domestic"),
	]
	for i in range(_info_labels.size()):
		_info_labels[i].text = lines[i] if i < lines.size() else ""
	# Colour title by satisfaction
	_info_labels[0].add_theme_color_override("font_color",
		Color(0.4, 1.0, 0.5) if sat > 0.75 else (Color(1.0, 0.85, 0.3) if sat > 0.45 else Color(1.0, 0.35, 0.35)))


# ─────────────────────────── LIGHTING ────────────────────────────────────────
func _update_lighting() -> void:
	var dl = Simulation.daylight()
	sun.light_energy = dl * 1.8
	var sky_mat = world_env.environment.sky.sky_material as ProceduralSkyMaterial
	sky_mat.sky_top_color = Color(0.22 * dl + 0.05, 0.44 * dl + 0.05, 0.78 * dl)
	sky_mat.sky_horizon_color = Color(0.70 * dl, 0.82 * dl, 0.95 * dl)

# ─────────────────────────── SIGNALS ──────────────────────────────────────────
func _on_news_posted(msg: String, _type: String) -> void:
	_news_queue.append(msg)

func _on_tick(_now: int) -> void:
	pass  # HUD updates in _process

# ─────────────────────────── HUD ──────────────────────────────────────────────
var _lbl_cash: Label
var _lbl_time: Label
var _lbl_status: Label
var _lbl_pax: Label
var _lbl_news: Label
var _news_display: String = ""
var _build_panel: Control
var _flights_panel: Control
var _airlines_panel: Control
var _proposals_panel: Control

func _init_hud() -> void:
	var cl = hud

	# Top bar background
	var topbar = ColorRect.new()
	topbar.color = Color(0.05, 0.07, 0.11, 0.90)
	topbar.size = Vector2(get_viewport().size.x, 44)
	topbar.position = Vector2(0, 0)
	cl.add_child(topbar)

	# Cash label
	_lbl_cash = Label.new()
	_lbl_cash.position = Vector2(12, 10)
	_lbl_cash.add_theme_font_size_override("font_size", 18)
	_lbl_cash.add_theme_color_override("font_color", Color(0.30, 0.90, 0.45))
	cl.add_child(_lbl_cash)

	# Time label
	_lbl_time = Label.new()
	_lbl_time.position = Vector2(260, 10)
	_lbl_time.add_theme_font_size_override("font_size", 18)
	_lbl_time.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	cl.add_child(_lbl_time)

	# Pax label
	_lbl_pax = Label.new()
	_lbl_pax.position = Vector2(460, 10)
	_lbl_pax.add_theme_font_size_override("font_size", 18)
	_lbl_pax.add_theme_color_override("font_color", Color(0.95, 0.85, 0.40))
	cl.add_child(_lbl_pax)

	# Status label (speed, mode)
	_lbl_status = Label.new()
	_lbl_status.position = Vector2(660, 10)
	_lbl_status.add_theme_font_size_override("font_size", 18)
	_lbl_status.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	cl.add_child(_lbl_status)

	# News ticker (bottom left)
	var news_bg = ColorRect.new()
	news_bg.color = Color(0.05, 0.07, 0.11, 0.75)
	news_bg.size = Vector2(500, 30)
	news_bg.position = Vector2(0, get_viewport().size.y - 30)
	cl.add_child(news_bg)
	_lbl_news = Label.new()
	_lbl_news.position = Vector2(8, get_viewport().size.y - 26)
	_lbl_news.add_theme_font_size_override("font_size", 14)
	_lbl_news.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0))
	cl.add_child(_lbl_news)

	# Build menu button
	var btn_build = _make_button("🏗  Build  [B]", Vector2(get_viewport().size.x - 220, 50))
	btn_build.pressed.connect(func(): _toggle_panel("build"))
	cl.add_child(btn_build)
	var btn_flights = _make_button("✈  Flights  [F]", Vector2(get_viewport().size.x - 220, 86))
	btn_flights.pressed.connect(func(): _toggle_panel("flights"))
	cl.add_child(btn_flights)
	var btn_airlines = _make_button("🤝 Airlines [A]", Vector2(get_viewport().size.x - 220, 122))
	btn_airlines.pressed.connect(func(): _toggle_panel("airlines"))
	cl.add_child(btn_airlines)
	var btn_proposals = _make_button("📋 Proposals [P]", Vector2(get_viewport().size.x - 220, 158))
	btn_proposals.pressed.connect(func(): _toggle_panel("proposals"))
	cl.add_child(btn_proposals)

	# Follow indicator (below status)
	_lbl_follow = Label.new()
	_lbl_follow.position = Vector2(660, 32)
	_lbl_follow.add_theme_font_size_override("font_size", 14)
	_lbl_follow.add_theme_color_override("font_color", Color(1.0, 0.9, 0.4))
	_lbl_follow.text = ""
	cl.add_child(_lbl_follow)

	# Side panels
	_build_panel    = _make_panel(Vector2(get_viewport().size.x - 280, 200), Vector2(260, 560))
	_flights_panel  = _make_panel(Vector2(get_viewport().size.x - 380, 200), Vector2(360, 500))
	_airlines_panel = _make_panel(Vector2(get_viewport().size.x - 380, 200), Vector2(360, 500))
	_proposals_panel = _make_panel(Vector2(get_viewport().size.x - 380, 200), Vector2(360, 500))
	_init_help_panel()
	for p in [_build_panel, _flights_panel, _airlines_panel, _proposals_panel, _help_panel]:
		p.visible = false
		cl.add_child(p)

	_populate_build_panel()
	_update_status_label()

func _make_button(text: String, pos: Vector2) -> Button:
	var b = Button.new()
	b.text = text
	b.position = pos
	b.size = Vector2(210, 30)
	b.add_theme_font_size_override("font_size", 13)
	b.add_theme_color_override("font_color", Color(0.90, 0.93, 1.0))
	b.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 1.0))
	return b

func _make_panel(pos: Vector2, sz: Vector2) -> Panel:
	var p = Panel.new()
	p.position = pos
	p.size = sz
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.14, 0.95)
	style.set_corner_radius_all(6)
	p.add_theme_stylebox_override("panel", style)
	return p

func _populate_build_panel() -> void:
	for c in _build_panel.get_children():
		c.queue_free()
	var title = Label.new()
	title.text = "— BUILD MENU —"
	title.position = Vector2(8, 6)
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", Color(0.50, 0.80, 1.0))
	_build_panel.add_child(title)

	var y = 32
	for code in BUILD_PALETTE:
		if not GameData.BUILDINGS.has(code):
			continue
		var bd = GameData.BUILDINGS[code]
		var row = Button.new()
		row.text = "  %s — %s" % [bd["name"], Simulation.fmt_money(bd["cost"])]
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.position = Vector2(4, y)
		row.size = Vector2(252, 24)
		row.add_theme_font_size_override("font_size", 12)
		var c_code = code  # capture
		row.pressed.connect(func(): start_build(c_code))
		_build_panel.add_child(row)
		y += 26

func _update_hud() -> void:
	_lbl_cash.text = "💰 %s" % Simulation.fmt_money(Simulation.cash)
	_lbl_time.text = "📅 Day %d  %02d:%02d" % [Simulation.day, Simulation.hour(), Simulation.minute()]
	_lbl_pax.text = "🧳 PAX: %d  Flights: %d" % [Simulation.passengers.size(), Simulation.flights.size()]
	_update_status_label()

func _update_status_label() -> void:
	var speed_names = ["⏸ PAUSED","▶ 1x","⏩ 4x","⏩⏩ 16x","⚡ 64x"]
	var mode = ""
	if _demolish_mode: mode = " | 🔨 DEMOLISH"
	elif _build_active: mode = " | 🏗 PLACING: %s" % GameData.BUILDINGS.get(_build_code, {}).get("name", "")
	_lbl_status.text = speed_names[Simulation.speed_idx] + mode

func _update_news_ticker(delta: float) -> void:
	_news_timer -= delta
	if _news_timer <= 0.0:
		if not _news_queue.is_empty():
			_news_display = _news_queue.pop_front()
			_news_timer = 5.0
		else:
			_news_timer = 1.0
	if _lbl_news:
		_lbl_news.text = _news_display

func _toggle_panel(name: String) -> void:
	if _panel_open == name:
		_close_panels()
		return
	_close_panels()
	_panel_open = name
	match name:
		"build":
			_build_panel.visible = true
		"flights":
			_refresh_flights_panel()
			_flights_panel.visible = true
		"airlines":
			_refresh_airlines_panel()
			_airlines_panel.visible = true
		"proposals":
			_refresh_proposals_panel()
			_proposals_panel.visible = true
		"help":
			_help_panel.visible = true

func _close_panels() -> void:
	_panel_open = ""
	for p in [_build_panel, _flights_panel, _airlines_panel, _proposals_panel, _help_panel]:
		p.visible = false

func _refresh_flights_panel() -> void:
	_clear_panel(_flights_panel)
	var title = _panel_label("— FLIGHT BOARD —", Vector2(8, 6), 14, Color(0.50, 0.80, 1.0))
	_flights_panel.add_child(title)
	var ph_names = ["SCHED","INBOUND","APPR","LAND","TAXI-IN","GATE",
	                "TURN","BOARD","PUSH","TAXI-OUT","TKOFF","DEPT","CANC","DIV"]
	var y = 32
	for f in Simulation.flights.values():
		if y > 470: break
		var air = Simulation.get_airline(f["airline_code"])
		var col = air["template"]["color"] if not air.is_empty() else Color.WHITE
		var lbl = _panel_label(
			"%s  %s→%s  [%s]" % [f["flight_no"], f["origin"], f["destination"], ph_names[f["phase"]]],
			Vector2(8, y), 12, col)
		_flights_panel.add_child(lbl)
		y += 20

func _refresh_airlines_panel() -> void:
	_clear_panel(_airlines_panel)
	var title = _panel_label("— AIRLINES —", Vector2(8, 6), 14, Color(0.50, 0.80, 1.0))
	_airlines_panel.add_child(title)
	var y = 32
	for air in Simulation.airlines:
		var col = air["template"]["color"]
		var status = "✓ SIGNED" if air["contract"] != null else "- No contract"
		var rep = "Rep: %.0f%%" % (air["reputation"] * 100)
		var lbl = _panel_label("%s  %s  %s" % [air["name"], status, rep], Vector2(8, y), 12, col)
		_airlines_panel.add_child(lbl)
		y += 20

func _refresh_proposals_panel() -> void:
	_clear_panel(_proposals_panel)
	var title = _panel_label("— PROPOSALS —", Vector2(8, 6), 14, Color(0.50, 0.80, 1.0))
	_proposals_panel.add_child(title)
	var y = 32
	if Simulation.pending_proposals.is_empty():
		_proposals_panel.add_child(_panel_label("No pending proposals.", Vector2(8, y), 12, Color.GRAY))
		return
	for i in range(Simulation.pending_proposals.size()):
		var pp = Simulation.pending_proposals[i]
		var air = Simulation.get_airline(pp["code"])
		var nm = air["name"] if not air.is_empty() else pp["code"]
		var c = pp["contract"]
		_proposals_panel.add_child(_panel_label(
			"%s — %d slots/day" % [nm, c["daily_slots"]], Vector2(8, y), 13, Color.WHITE))
		y += 18
		_proposals_panel.add_child(_panel_label(
			"  Fee mult: %.2f  |  %d months" % [c["fee_multiplier"], c["months_remaining"]],
			Vector2(8, y), 11, Color.LIGHT_GRAY))
		y += 16
		var idx = i
		var accept_btn = Button.new()
		accept_btn.text = "✓ Accept"
		accept_btn.position = Vector2(16, y)
		accept_btn.size = Vector2(90, 22)
		accept_btn.pressed.connect(func():
			Simulation.accept_proposal(idx)
			_refresh_proposals_panel())
		var reject_btn = Button.new()
		reject_btn.text = "✗ Reject"
		reject_btn.position = Vector2(116, y)
		reject_btn.size = Vector2(90, 22)
		reject_btn.pressed.connect(func():
			Simulation.reject_proposal(idx)
			_refresh_proposals_panel())
		_proposals_panel.add_child(accept_btn)
		_proposals_panel.add_child(reject_btn)
		y += 30

func _clear_panel(panel: Control) -> void:
	for c in panel.get_children():
		c.queue_free()

func _panel_label(text: String, pos: Vector2, size: int, col: Color) -> Label:
	var l = Label.new()
	l.text = text
	l.position = pos
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l

func _update_follow_label() -> void:
	if _lbl_follow == null: return
	if _follow_mode and _selected_pid >= 0:
		var p = Simulation.passengers.get(_selected_pid, {})
		_lbl_follow.text = "🎥 TRACKING: " + p.get("display_name", "???")
	else:
		_lbl_follow.text = ""

func _init_help_panel() -> void:
	_help_panel = _make_panel(Vector2(get_viewport().size.x / 2 - 200, 150), Vector2(400, 420))
	var title = _panel_label("— AIRPORT COMMANDS —", Vector2(100, 15), 18, Color(0.4, 0.8, 1.0))
	_help_panel.add_child(title)
	
	var help_text = [
		"[W,A,S,D]  Pan Camera",
		"[Q, E]      Rotate Camera",
		"[Wheel]     Zoom In/Out",
		"",
		"[B]         Build Menu",
		"[D]         Demolish Mode",
		"[R]         Rotate Building",
		"",
		"[Click Pax] View Info Card",
		"[F]         Follow Passenger",
		"",
		"[F, A, P]   Flight/Airline/Proposals",
		"[Tab]       Cycle Speed",
		"[Space]     Pause / Resume",
		"[Esc]       Exit Modes / Panels",
		"[H]         Toggle Help"
	]
	
	var y = 60
	for line in help_text:
		var l = _panel_label(line, Vector2(60, y), 14, Color.WHITE)
		_help_panel.add_child(l)
		y += 20
