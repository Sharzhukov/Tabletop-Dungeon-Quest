class_name BoardView3D
extends Node3D

signal board_cell_clicked(coords: Vector2i, dir_from_player: String, is_explored: bool)
signal board_cell_hovered(coords: Vector2i, dir_from_player: String, is_explored: bool)

const CELL_SIZE: float = 3.9
const TILE_THICKNESS: float = 0.36

var _camera_pivot: Node3D
var _camera: Camera3D
var _sun: DirectionalLight3D
var _tiles_root: Node3D
var _tokens_root: Node3D
var _exits_root: Node3D
var _ghost_root: Node3D

var _is_top_down: bool = false
var _yaw_deg: float = -35.0
var _target_yaw_deg: float = -35.0
var _ortho_size: float = 11.2
var _target_ortho_size: float = 11.2
var _target_pivot_pos: Vector3 = Vector3.ZERO

var _pan_dragging: bool = false
var _orbit_dragging: bool = false
var _lmb_press_pos: Vector2 = Vector2.ZERO
var _lmb_down: bool = false

var _current_projection: Dictionary = {}
var _hovered_coords: Vector2i = Vector2i(9999, 9999)
var _ghost_rotation_deg: int = 0

var _mat_wood_desk: ShaderMaterial
var _mat_stone_floor: ShaderMaterial
var _mat_entrance_floor: ShaderMaterial
var _mat_exit_pad_shader: ShaderMaterial
var _mat_step_ring_shader: ShaderMaterial
var _mat_wall_stone: StandardMaterial3D
var _mat_wall_trim: StandardMaterial3D
var _mat_wood_prop: StandardMaterial3D
var _mat_iron_prop: StandardMaterial3D
var _mat_gold_accent: StandardMaterial3D
var _mat_glow_arch: StandardMaterial3D
var _mat_water: StandardMaterial3D
var _mat_ghost_ok: StandardMaterial3D
var _mat_ghost_bad: StandardMaterial3D


func _ready() -> void:
	_setup_materials()
	_setup_infinite_table_and_lighting()
	_setup_camera()

	_tiles_root = Node3D.new()
	_tiles_root.name = "TilesRoot"
	add_child(_tiles_root)

	_exits_root = Node3D.new()
	_exits_root.name = "ExitsRoot"
	add_child(_exits_root)

	_tokens_root = Node3D.new()
	_tokens_root.name = "TokensRoot"
	add_child(_tokens_root)

	_ghost_root = Node3D.new()
	_ghost_root.name = "GhostPreviewRoot"
	_ghost_root.visible = false
	add_child(_ghost_root)

	if AppSession != null:
		AppSession.settings_changed.connect(_on_settings_changed)
		_on_settings_changed(AppSession.user_settings)


func _process(delta: float) -> void:
	var cam_speed := float(AppSession.user_settings.get("camera_speed", 1.0)) if AppSession != null else 1.0
	var move_in := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move_in.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move_in.y += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move_in.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move_in.x += 1.0

	if move_in.length_squared() > 0.001 and not _is_typing_in_ui():
		move_in = move_in.normalized()
		var right := _camera.global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
		var forward := Vector3(_camera.global_transform.basis.z.x, 0.0, _camera.global_transform.basis.z.z).normalized()
		_target_pivot_pos += (right * move_in.x + forward * move_in.y) * (_ortho_size * 1.15 * cam_speed * delta)

	if not _is_typing_in_ui():
		if Input.is_key_pressed(KEY_Q):
			_target_yaw_deg -= 75.0 * delta
		if Input.is_key_pressed(KEY_E):
			_target_yaw_deg += 75.0 * delta

	var reduced := bool(AppSession.user_settings.get("reduced_animations", false)) if AppSession != null else false
	var smooth := 1.0 if reduced else clampf(delta * 11.5, 0.0, 1.0)
	_camera_pivot.position = _camera_pivot.position.lerp(_target_pivot_pos, smooth)
	_ortho_size = lerpf(_ortho_size, _target_ortho_size, smooth)
	_yaw_deg = lerpf(_yaw_deg, _target_yaw_deg, smooth)
	if _camera != null:
		_camera.size = _ortho_size
	_apply_camera_angles()


func _is_typing_in_ui() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var f := vp.gui_get_focus_owner()
	return f is LineEdit or f is TextEdit


func _on_settings_changed(settings: Dictionary) -> void:
	if _sun != null:
		_sun.shadow_enabled = bool(settings.get("shadows_enabled", true))


func focus_whole_board(cells: Dictionary) -> void:
	if cells.is_empty():
		_target_pivot_pos = Vector3.ZERO
		_set_zoom(11.0)
		return
	var min_x := 0
	var max_x := 0
	var min_y := 0
	var max_y := 0
	for k in cells.keys():
		var c := MatchState.parse_cell_key(str(k))
		min_x = mini(min_x, c.x)
		max_x = maxi(max_x, c.x)
		min_y = mini(min_y, c.y)
		max_y = maxi(max_y, c.y)
	var cx := float(min_x + max_x) * 0.5 * CELL_SIZE
	var cz := float(min_y + max_y) * 0.5 * CELL_SIZE
	_target_pivot_pos = Vector3(cx, 0.0, cz)
	var span := maxi(max_x - min_x + 1, max_y - min_y + 1)
	_set_zoom(clampf(float(span) * 3.8 + 7.2, 8.8, 38.0))


func focus_cell(cell_key: String) -> void:
	var c := MatchState.parse_cell_key(cell_key)
	_target_pivot_pos = Vector3(float(c.x) * CELL_SIZE, 0.0, float(c.y) * CELL_SIZE)


func toggle_top_down() -> bool:
	_is_top_down = not _is_top_down
	_apply_camera_angles()
	return _is_top_down


func set_ghost_rotation(rot_deg: int) -> void:
	_ghost_rotation_deg = rot_deg
	_rebuild_pending_exploration_ghost()


func is_pending_orientation_legal(rot_deg: int) -> bool:
	var pending: Dictionary = _current_projection.get("pending_exploration", {})
	if pending.is_empty():
		return false
	var dir := str(pending.get("direction", ""))
	if not RulesEngine.OPPOSITE_DIR.has(dir):
		return false
	var def_links: Dictionary = pending.get("default_links", {})
	var rotated := RulesEngine._rotate_links(def_links, rot_deg)
	var opp: String = RulesEngine.OPPOSITE_DIR[dir]
	return str(rotated.get(opp, "link_solid_wall")) != "link_solid_wall"


func sync_from_projection(projection: Dictionary) -> void:
	_current_projection = projection.duplicate(true)

	for child in _tiles_root.get_children():
		child.queue_free()
	for child in _exits_root.get_children():
		child.queue_free()
	for child in _tokens_root.get_children():
		child.queue_free()

	var cells: Dictionary = projection.get("board_cells", {})
	var p_coords := _get_viewer_cell_coords()
	var viewer_cell_key := MatchState.cell_key(p_coords)

	for cell_key in cells.keys():
		var cell: Dictionary = cells[cell_key]
		var coords := MatchState.parse_cell_key(str(cell_key))
		var is_focus := (str(cell_key) == viewer_cell_key) or (coords == _hovered_coords)
		_spawn_rich_room_tile(_tiles_root, coords, cell, is_focus, false, true)

	_spawn_interactive_neighbor_pads(projection)
	_rebuild_pending_exploration_ghost()

	var players: Array = projection.get("players", [])
	var per_cell_counts: Dictionary = {}
	var active_seat := int(projection.get("active_seat", 0))
	for p in players:
		if not bool(p.get("is_alive", true)):
			continue
		var ck := str(p.get("cell_key", "0,0"))
		var idx_in_cell := int(per_cell_counts.get(ck, 0))
		per_cell_counts[ck] = idx_in_cell + 1
		_spawn_sculpted_hero_miniature(MatchState.parse_cell_key(ck), idx_in_cell, p, int(p.get("seat", -1)) == active_seat)

	var combat: Dictionary = projection.get("active_combat", {})
	var active_combat_roaming_id := str(combat.get("roaming_token_id", ""))

	var roaming: Dictionary = projection.get("roaming_monsters", {})
	for tok_id in roaming.keys():
		if str(tok_id) == active_combat_roaming_id:
			continue
		var rm: Dictionary = roaming[tok_id]
		_spawn_sculpted_monster_miniature(
			MatchState.parse_cell_key(str(rm.get("cell_key", "0,0"))),
			str(rm.get("card_id", "")),
			str(rm.get("title", "Монстр")),
			int(rm.get("base_power", 4))
		)

	if not combat.is_empty():
		var c_coords := MatchState.parse_cell_key(str(combat.get("cell_key", "0,0")))
		_spawn_sculpted_monster_miniature(
			c_coords,
			str(combat.get("creature_card_id", "")),
			str(combat.get("creature_title", "Существо")),
			int(combat.get("creature_base_power", 4))
		)


func _rebuild_pending_exploration_ghost() -> void:
	for ch in _ghost_root.get_children():
		ch.queue_free()

	var pending: Dictionary = _current_projection.get("pending_exploration", {})
	if pending.is_empty():
		_ghost_root.visible = false
		return

	_ghost_root.visible = true
	var dest_coords := MatchState.parse_cell_key(str(pending.get("dest_key", "0,0")))
	var def_links: Dictionary = pending.get("default_links", {})
	var rotated_links := RulesEngine._rotate_links(def_links, _ghost_rotation_deg)
	var legal := is_pending_orientation_legal(_ghost_rotation_deg)

	var preview_cell := {
		"tile_id": str(pending.get("tile_id", "")),
		"side": str(pending.get("side", "side_a")),
		"title": str(pending.get("title", "Новая комната")),
		"is_entrance": false,
		"links": rotated_links
	}

	# Render REAL 3D room tile architecture, walls, doors & interior props at the target cell, slightly elevated!
	_spawn_rich_room_tile(_ghost_root, dest_coords, preview_cell, true, true, legal)


func handle_viewport_input(event: InputEvent, viewport_local_pos: Vector2 = Vector2(-1, -1)) -> void:
	var cam_speed := float(AppSession.user_settings.get("camera_speed", 1.0)) if AppSession != null else 1.0
	var invert_orb := bool(AppSession.user_settings.get("invert_orbit", false)) if AppSession != null else false

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_pan_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_orbit_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_lmb_down = true
				_lmb_press_pos = mb.position if viewport_local_pos.x < 0 else viewport_local_pos
			else:
				if _lmb_down:
					var cur_p := mb.position if viewport_local_pos.x < 0 else viewport_local_pos
					if cur_p.distance_to(_lmb_press_pos) < 8.0:
						_handle_board_left_click(cur_p)
				_lmb_down = false
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_set_zoom(_target_ortho_size - 1.25)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_zoom(_target_ortho_size + 1.25)

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var cur_pos := mm.position if viewport_local_pos.x < 0 else viewport_local_pos
		if _pan_dragging or (_lmb_down and cur_pos.distance_to(_lmb_press_pos) >= 8.0):
			var right := _camera.global_transform.basis.x
			var up_proj := Vector3(_camera.global_transform.basis.y.x, 0.0, _camera.global_transform.basis.y.z).normalized()
			var factor := _ortho_size * 0.0024 * cam_speed
			_target_pivot_pos -= right * mm.relative.x * factor
			_target_pivot_pos += up_proj * mm.relative.y * factor
		elif _orbit_dragging:
			var sign_val := 1.0 if invert_orb else -1.0
			_target_yaw_deg += sign_val * mm.relative.x * 0.38 * cam_speed
		else:
			_update_mouse_hover(cur_pos)


func _raycast_table_plane(screen_pos: Vector2) -> Variant:
	if _camera == null:
		return null
	var origin := _camera.project_ray_origin(screen_pos)
	var normal := _camera.project_ray_normal(screen_pos)
	return Plane(Vector3.UP, TILE_THICKNESS * 0.5).intersects_ray(origin, normal)


func _screen_to_grid_coords(screen_pos: Vector2) -> Variant:
	var hit = _raycast_table_plane(screen_pos)
	if hit == null:
		return null
	var h := hit as Vector3
	return Vector2i(roundi(h.x / CELL_SIZE), roundi(h.z / CELL_SIZE))


func _get_viewer_cell_coords() -> Vector2i:
	var viewer_seat := int(_current_projection.get("viewer_seat", 0))
	for p in _current_projection.get("players", []):
		if int(p.get("seat", -1)) == viewer_seat:
			return MatchState.parse_cell_key(str(p.get("cell_key", "0,0")))
	return Vector2i.ZERO


static func _neighbor_direction(from_c: Vector2i, to_c: Vector2i) -> String:
	var diff := to_c - from_c
	if diff == Vector2i(0, -1): return "N"
	if diff == Vector2i(1, 0): return "E"
	if diff == Vector2i(0, 1): return "S"
	if diff == Vector2i(-1, 0): return "W"
	return ""


func _update_mouse_hover(screen_pos: Vector2) -> void:
	var cell_v = _screen_to_grid_coords(screen_pos)
	if cell_v == null:
		return
	var coords := cell_v as Vector2i
	if coords == _hovered_coords:
		return
	_hovered_coords = coords
	var p_coords := _get_viewer_cell_coords()
	var dir := _neighbor_direction(p_coords, _hovered_coords)
	var cells: Dictionary = _current_projection.get("board_cells", {})
	var is_explored := cells.has(MatchState.cell_key(_hovered_coords))
	board_cell_hovered.emit(_hovered_coords, dir, is_explored)


func _handle_board_left_click(screen_pos: Vector2) -> void:
	var cell_v = _screen_to_grid_coords(screen_pos)
	if cell_v == null:
		return
	var coords := cell_v as Vector2i
	var p_coords := _get_viewer_cell_coords()
	var dir := _neighbor_direction(p_coords, coords)
	var cells: Dictionary = _current_projection.get("board_cells", {})
	var is_explored := cells.has(MatchState.cell_key(coords))
	board_cell_clicked.emit(coords, dir, is_explored)


func _setup_materials() -> void:
	var wood_shader := Shader.new()
	wood_shader.code = """
shader_type spatial;
uniform vec3 wood_dark : source_color = vec3(0.18, 0.11, 0.075);
uniform vec3 wood_light : source_color = vec3(0.28, 0.18, 0.12);
uniform vec3 grid_tint : source_color = vec3(0.50, 0.37, 0.22);
uniform float cell_size = 3.9;
varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	float plank_id = floor(v_world.z * 0.85);
	float seam = smoothstep(0.025, 0.0, abs(fract(v_world.z * 0.85) - 0.5) - 0.475);
	float grain = sin(v_world.x * 2.0 + sin(v_world.z * 6.8) * 1.3 + hash21(vec2(plank_id, 1.0)) * 6.28) * 0.5 + 0.5;
	vec3 wood = mix(wood_dark, wood_light, grain * 0.72 + hash21(vec2(plank_id, 2.0)) * 0.28);
	wood *= (1.0 - seam * 0.38);

	vec2 g = abs(fract((v_world.xz + vec2(cell_size * 0.5)) / cell_size) - 0.5);
	float line = 1.0 - smoothstep(0.005, 0.015, min(g.x, g.y));
	vec3 col = mix(wood, grid_tint, line * 0.22);

	ALBEDO = col;
	ROUGHNESS = 0.74;
	SPECULAR = 0.28;
}
"""
	_mat_wood_desk = ShaderMaterial.new()
	_mat_wood_desk.shader = wood_shader
	_mat_wood_desk.set_shader_parameter("cell_size", CELL_SIZE)

	var stone_shader := Shader.new()
	stone_shader.code = """
shader_type spatial;
uniform vec3 base_col : source_color = vec3(0.39, 0.40, 0.45);
uniform vec3 mortar_col : source_color = vec3(0.17, 0.17, 0.20);
varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
}

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec2 uv = v_local.xz * 1.65;
	vec2 row = floor(uv);
	if (mod(row.y, 2.0) > 0.5) {
		uv.x += 0.5;
	}
	vec2 cell = floor(uv);
	vec2 f = fract(uv);
	float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
	float mortar = 1.0 - smoothstep(0.03, 0.085, edge);
	float variation = (h21(cell) - 0.5) * 0.14;
	vec3 stone = base_col + vec3(variation);
	ALBEDO = mix(stone, mortar_col, mortar * 0.88);
	ROUGHNESS = 0.85;
}
"""
	_mat_stone_floor = ShaderMaterial.new()
	_mat_stone_floor.shader = stone_shader

	_mat_entrance_floor = ShaderMaterial.new()
	_mat_entrance_floor.shader = stone_shader
	_mat_entrance_floor.set_shader_parameter("base_col", Color(0.55, 0.45, 0.32))
	_mat_entrance_floor.set_shader_parameter("mortar_col", Color(0.25, 0.19, 0.13))

	var frame_shader := Shader.new()
	frame_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix;
uniform vec4 frame_color : source_color = vec4(0.96, 0.78, 0.34, 0.85);

void fragment() {
	vec2 p = abs(UV - vec2(0.5)) * 2.0;
	float border = smoothstep(0.84, 0.90, max(p.x, p.y)) * (1.0 - smoothstep(0.96, 1.0, max(p.x, p.y)));
	float corner_mask = step(0.52, p.x) * step(0.52, p.y);
	float center_diamond = 1.0 - smoothstep(0.11, 0.15, p.x + p.y);
	float inner_ring = smoothstep(0.22, 0.25, length(p)) * (1.0 - smoothstep(0.27, 0.30, length(p)));

	float pulse = 0.78 + 0.22 * sin(TIME * 3.0);
	float alpha = (border * corner_mask * 0.95 + center_diamond * 0.55 + inner_ring * 0.45) * frame_color.a * pulse;
	ALBEDO = frame_color.rgb;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""
	_mat_exit_pad_shader = ShaderMaterial.new()
	_mat_exit_pad_shader.shader = frame_shader

	_mat_step_ring_shader = ShaderMaterial.new()
	_mat_step_ring_shader.shader = frame_shader
	_mat_step_ring_shader.set_shader_parameter("frame_color", Color(0.36, 0.94, 0.62, 0.88))

	_mat_wall_stone = StandardMaterial3D.new()
	_mat_wall_stone.albedo_color = Color(0.30, 0.31, 0.36)
	_mat_wall_stone.roughness = 0.88

	_mat_wall_trim = StandardMaterial3D.new()
	_mat_wall_trim.albedo_color = Color(0.42, 0.43, 0.48)
	_mat_wall_trim.roughness = 0.78

	_mat_wood_prop = StandardMaterial3D.new()
	_mat_wood_prop.albedo_color = Color(0.48, 0.30, 0.17)
	_mat_wood_prop.roughness = 0.74

	_mat_iron_prop = StandardMaterial3D.new()
	_mat_iron_prop.albedo_color = Color(0.62, 0.66, 0.72)
	_mat_iron_prop.metallic = 0.76
	_mat_iron_prop.roughness = 0.30

	_mat_gold_accent = StandardMaterial3D.new()
	_mat_gold_accent.albedo_color = Color(0.95, 0.75, 0.28)
	_mat_gold_accent.metallic = 0.68
	_mat_gold_accent.roughness = 0.24

	_mat_glow_arch = StandardMaterial3D.new()
	_mat_glow_arch.albedo_color = Color(0.98, 0.76, 0.32)
	_mat_glow_arch.emission_enabled = true
	_mat_glow_arch.emission = Color(0.94, 0.60, 0.18)
	_mat_glow_arch.emission_energy_multiplier = 0.75

	_mat_water = StandardMaterial3D.new()
	_mat_water.albedo_color = Color(0.20, 0.72, 0.84, 0.88)
	_mat_water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_water.emission_enabled = true
	_mat_water.emission = Color(0.18, 0.64, 0.74)
	_mat_water.emission_energy_multiplier = 0.65
	_mat_water.roughness = 0.14

	_mat_ghost_ok = StandardMaterial3D.new()
	_mat_ghost_ok.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_ghost_ok.albedo_color = Color(0.25, 0.92, 0.54, 0.55)
	_mat_ghost_ok.emission_enabled = true
	_mat_ghost_ok.emission = Color(0.20, 0.85, 0.45)
	_mat_ghost_ok.emission_energy_multiplier = 0.65

	_mat_ghost_bad = StandardMaterial3D.new()
	_mat_ghost_bad.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_ghost_bad.albedo_color = Color(0.95, 0.24, 0.24, 0.60)
	_mat_ghost_bad.emission_enabled = true
	_mat_ghost_bad.emission = Color(0.88, 0.18, 0.18)
	_mat_ghost_bad.emission_energy_multiplier = 0.65


func _setup_infinite_table_and_lighting() -> void:
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.13, 0.085, 0.065)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.97, 0.90, 0.78)
	env.ambient_light_energy = 0.66
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.15, 0.10, 0.075)
	env.fog_density = 0.0040
	env_node.environment = env
	add_child(env_node)

	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-54.0, -36.0, 0.0)
	_sun.light_color = Color(1.0, 0.95, 0.85)
	_sun.light_energy = 1.35
	_sun.shadow_enabled = true
	add_child(_sun)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-35.0, 145.0, 0.0)
	fill.light_color = Color(0.70, 0.80, 0.96)
	fill.light_energy = 0.38
	fill.shadow_enabled = false
	add_child(fill)

	var desk := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(2000.0, 2000.0)
	desk.mesh = plane
	desk.material_override = _mat_wood_desk
	desk.position = Vector3(0.0, -0.01, 0.0)
	add_child(desk)


func _setup_camera() -> void:
	_camera_pivot = Node3D.new()
	_camera_pivot.name = "CameraPivot"
	add_child(_camera_pivot)

	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = _ortho_size
	_camera.near = 0.1
	_camera.far = 350.0
	_camera.current = true
	_camera_pivot.add_child(_camera)
	_apply_camera_angles()


func _apply_camera_angles() -> void:
	if _camera_pivot == null or _camera == null:
		return
	var pitch_deg := -89.0 if _is_top_down else -46.0
	_camera_pivot.rotation_degrees = Vector3(0.0, _yaw_deg, 0.0)
	var dist := 36.0
	var pitch_rad := deg_to_rad(-pitch_deg)
	_camera.position = Vector3(0.0, sin(pitch_rad) * dist, cos(pitch_rad) * dist)
	_camera.look_at(_camera_pivot.global_position, Vector3.UP)


func _set_zoom(new_size: float) -> void:
	_target_ortho_size = clampf(new_size, 6.0, 46.0)


func _spawn_interactive_neighbor_pads(projection: Dictionary) -> void:
	if str(projection.get("phase", "")) != MatchState.PHASE_TURN_MAIN:
		return
	# When a room tile is already drawn and awaiting placement, hide other neighbor pads so focus is 100% on placing it!
	if not (projection.get("pending_exploration", {}) as Dictionary).is_empty():
		return

	var viewer_seat := int(projection.get("viewer_seat", 0))
	if viewer_seat != int(projection.get("active_seat", -1)):
		return

	var viewer_mp := 0
	for p in projection.get("players", []):
		if int(p.get("seat", -1)) == viewer_seat:
			viewer_mp = int(p.get("move_points", 0))
			break
	if viewer_mp <= 0:
		return

	var p_coords := _get_viewer_cell_coords()
	var cells: Dictionary = projection.get("board_cells", {})
	var cur_cell: Dictionary = cells.get(MatchState.cell_key(p_coords), {})
	var cur_links: Dictionary = cur_cell.get("links", {})

	for dir_key in ["N", "E", "S", "W"]:
		var out_lid := str(cur_links.get(dir_key, "link_solid_wall"))
		if out_lid == "link_solid_wall":
			continue
		var n_coords: Vector2i = p_coords + RulesEngine.DIR_OFFSETS[dir_key]
		var n_key := MatchState.cell_key(n_coords)
		var is_open := cells.has(n_key)

		if is_open:
			var opp: String = RulesEngine.OPPOSITE_DIR[dir_key]
			var in_lid := str(cells[n_key].get("links", {}).get(opp, "link_solid_wall"))
			if in_lid == "link_solid_wall":
				continue
		elif int(projection.get("unrevealed_tiles_remaining", 0)) <= 0:
			continue

		var pad_holder := Node3D.new()
		pad_holder.position = Vector3(float(n_coords.x) * CELL_SIZE, 0.0, float(n_coords.y) * CELL_SIZE)
		_exits_root.add_child(pad_holder)

		var frame_quad := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(CELL_SIZE * 0.82, CELL_SIZE * 0.82)
		frame_quad.mesh = pm
		frame_quad.material_override = _mat_step_ring_shader if is_open else _mat_exit_pad_shader
		frame_quad.position = Vector3(0.0, (TILE_THICKNESS + 0.035) if is_open else 0.03, 0.0)
		pad_holder.add_child(frame_quad)

		var hint := _make_world_label(
			"Открыть [%s]" % dir_key if not is_open else "Войти [%s]" % dir_key,
			Color(0.62, 1.0, 0.78) if is_open else Color(1.0, 0.88, 0.48),
			0.0080
		)
		hint.position = Vector3(0.0, (TILE_THICKNESS + 0.26) if is_open else 0.24, 0.0)
		pad_holder.add_child(hint)


func _spawn_rich_room_tile(parent_node: Node3D, coords: Vector2i, cell: Dictionary, show_title_label: bool, is_preview: bool, is_legal: bool) -> void:
	var holder := Node3D.new()
	holder.position = Vector3(
		float(coords.x) * CELL_SIZE,
		0.14 if is_preview else 0.0,
		float(coords.y) * CELL_SIZE
	)
	parent_node.add_child(holder)

	var is_ent := bool(cell.get("is_entrance", false))
	var half := CELL_SIZE * 0.46

	# Glowing legality halo underneath previewed room tile so player sees green (valid doors) vs red (blocked by wall)!
	if is_preview:
		var halo := _make_box(
			Vector3(CELL_SIZE * 1.02, 0.10, CELL_SIZE * 1.02),
			_mat_ghost_ok if is_legal else _mat_ghost_bad
		)
		halo.position = Vector3(0.0, 0.05, 0.0)
		holder.add_child(halo)

	var plinth := _make_box(Vector3(CELL_SIZE * 0.95, TILE_THICKNESS * 0.55, CELL_SIZE * 0.95), _mat_wall_stone)
	plinth.position = Vector3(0.0, TILE_THICKNESS * 0.275, 0.0)
	holder.add_child(plinth)

	var slab := MeshInstance3D.new()
	var slab_mesh := BoxMesh.new()
	slab_mesh.size = Vector3(CELL_SIZE * 0.91, TILE_THICKNESS * 0.5, CELL_SIZE * 0.91)
	slab.mesh = slab_mesh
	slab.position = Vector3(0.0, TILE_THICKNESS * 0.75, 0.0)
	slab.material_override = _mat_entrance_floor if is_ent else _mat_stone_floor
	holder.add_child(slab)

	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var pillar := _make_box(Vector3(0.28, 0.58, 0.28), _mat_wall_stone)
			pillar.position = Vector3(sx * (half - 0.12), TILE_THICKNESS + 0.29, sz * (half - 0.12))
			holder.add_child(pillar)
			var cap_mat: Material = _mat_gold_accent if is_ent else (_mat_ghost_ok if (is_preview and is_legal) else (_mat_ghost_bad if is_preview else _mat_wall_trim))
			var cap := _make_box(Vector3(0.33, 0.08, 0.33), cap_mat)
			cap.position = Vector3(sx * (half - 0.12), TILE_THICKNESS + 0.60, sz * (half - 0.12))
			holder.add_child(cap)

	var links: Dictionary = cell.get("links", {})
	for dir_v in ["N", "S", "E", "W"]:
		var dir_str := str(dir_v)
		var lid := str(links.get(dir_str, "link_solid_wall"))
		_build_wall_or_doorway(holder, dir_str, lid, half)

	_populate_room_decor(holder, str(cell.get("tile_id", "")), str(cell.get("side", "")), is_ent)

	if is_preview:
		var status_txt := "%s (%d°)\n%s" % [
			str(cell.get("title", "Комната")),
			_ghost_rotation_deg,
			"✓ Проход совмещён (ЛКМ — поставить)" if is_legal else "✕ Стена закрывает вход! Нажмите [R]"
		]
		var lbl := _make_world_label(
			status_txt,
			Color(0.55, 1.0, 0.72) if is_legal else Color(1.0, 0.55, 0.55),
			0.0076
		)
		lbl.position = Vector3(0.0, TILE_THICKNESS + 1.55, 0.0)
		holder.add_child(lbl)
	elif is_ent or show_title_label:
		var lbl := _make_world_label(str(cell.get("title", "Комната")), Color(0.98, 0.92, 0.76), 0.0075)
		lbl.position = Vector3(0.0, TILE_THICKNESS + 1.48, -half * 0.78)
		holder.add_child(lbl)


func _build_wall_or_doorway(holder: Node3D, dir_str: String, link_id: String, half: float) -> void:
	var side_node := Node3D.new()
	var rot_map := {"N": 0.0, "E": -90.0, "S": 180.0, "W": 90.0}
	side_node.rotation_degrees = Vector3(0.0, float(rot_map[dir_str]), 0.0)
	holder.add_child(side_node)

	var z_edge := -half + 0.10
	var span := CELL_SIZE * 0.72

	match link_id:
		"link_solid_wall":
			var wall := _make_box(Vector3(span, 0.44, 0.20), _mat_wall_stone)
			wall.position = Vector3(0.0, TILE_THICKNESS + 0.22, z_edge)
			side_node.add_child(wall)
			var trim := _make_box(Vector3(span + 0.04, 0.07, 0.24), _mat_wall_trim)
			trim.position = Vector3(0.0, TILE_THICKNESS + 0.45, z_edge)
			side_node.add_child(trim)
		"link_wooden_door":
			for s in [-1.0, 1.0]:
				var jamb := _make_box(Vector3(span * 0.26, 0.46, 0.20), _mat_wall_stone)
				jamb.position = Vector3(s * span * 0.37, TILE_THICKNESS + 0.23, z_edge)
				side_node.add_child(jamb)
			var door_leaf := _make_box(Vector3(span * 0.42, 0.40, 0.10), _mat_wood_prop)
			door_leaf.position = Vector3(-0.18, TILE_THICKNESS + 0.20, z_edge + 0.14)
			door_leaf.rotation_degrees = Vector3(0.0, 28.0, 0.0)
			side_node.add_child(door_leaf)
			var threshold := _make_box(Vector3(span * 0.46, 0.05, 0.24), _mat_glow_arch)
			threshold.position = Vector3(0.0, TILE_THICKNESS + 0.025, z_edge)
			side_node.add_child(threshold)
		"link_rubble_gap":
			for i in range(4):
				var rock := _make_sphere(0.17, _mat_wall_stone)
				rock.position = Vector3(-0.75 + float(i) * 0.50, TILE_THICKNESS + 0.14, z_edge + (0.06 if i % 2 == 0 else -0.04))
				side_node.add_child(rock)
		_:
			for s in [-1.0, 1.0]:
				var post := _make_box(Vector3(0.22, 0.52, 0.22), _mat_wall_stone)
				post.position = Vector3(s * 0.58, TILE_THICKNESS + 0.26, z_edge)
				side_node.add_child(post)
			var sill := _make_box(Vector3(0.94, 0.05, 0.22), _mat_glow_arch)
			sill.position = Vector3(0.0, TILE_THICKNESS + 0.025, z_edge)
			side_node.add_child(sill)


func _populate_room_decor(holder: Node3D, tile_id: String, side_key: String, is_entrance: bool) -> void:
	if is_entrance:
		var mat_carpet := StandardMaterial3D.new()
		mat_carpet.albedo_color = Color(0.64, 0.18, 0.18)
		mat_carpet.roughness = 0.88
		var carpet1 := _make_box(Vector3(0.86, 0.03, CELL_SIZE * 0.78), mat_carpet)
		carpet1.position = Vector3(0.0, TILE_THICKNESS + 0.015, 0.0)
		holder.add_child(carpet1)
		var carpet2 := _make_box(Vector3(CELL_SIZE * 0.78, 0.03, 0.86), mat_carpet)
		carpet2.position = Vector3(0.0, TILE_THICKNESS + 0.016, 0.0)
		holder.add_child(carpet2)

		for sx in [-1.0, 1.0]:
			var stand := _make_cylinder(0.08, 0.14, 0.22, _mat_iron_prop)
			stand.position = Vector3(sx, TILE_THICKNESS + 0.11, -1.0)
			holder.add_child(stand)
			var bowl := _make_torus(0.11, 0.21, _mat_iron_prop)
			bowl.position = Vector3(sx, TILE_THICKNESS + 0.23, -1.0)
			holder.add_child(bowl)
			var flame := _make_prism(Vector3(0.22, 0.26, 0.22), _mat_glow_arch)
			flame.position = Vector3(sx, TILE_THICKNESS + 0.36, -1.0)
			holder.add_child(flame)
		return

	match tile_id:
		"tile_room_01":
			var crate := _make_box(Vector3(0.48, 0.44, 0.48), _mat_wood_prop)
			crate.position = Vector3(-0.92, TILE_THICKNESS + 0.22, -0.78)
			crate.rotation_degrees.y = 15.0
			holder.add_child(crate)
			var barrel := _make_cylinder(0.21, 0.21, 0.50, _mat_wood_prop)
			barrel.position = Vector3(-0.92, TILE_THICKNESS + 0.25, 0.68)
			holder.add_child(barrel)
			for hy in [0.14, 0.36]:
				var hoop := _make_torus(0.19, 0.23, _mat_iron_prop)
				hoop.position = Vector3(-0.92, TILE_THICKNESS + hy, 0.68)
				holder.add_child(hoop)
			if side_key == "side_b":
				var boulder := _make_sphere(0.28, _mat_wall_stone)
				boulder.position = Vector3(0.78, TILE_THICKNESS + 0.20, 0.75)
				holder.add_child(boulder)
		"tile_room_02":
			var rack := _make_box(Vector3(1.14, 0.64, 0.22), _mat_wood_prop)
			rack.position = Vector3(0.0, TILE_THICKNESS + 0.32, -0.96)
			holder.add_child(rack)
			for bx in [-0.34, 0.0, 0.34]:
				var blade := _make_box(Vector3(0.08, 0.54, 0.03), _mat_iron_prop)
				blade.position = Vector3(bx, TILE_THICKNESS + 0.42, -0.83)
				holder.add_child(blade)
				var tip := _make_prism(Vector3(0.08, 0.12, 0.03), _mat_iron_prop)
				tip.position = Vector3(bx, TILE_THICKNESS + 0.75, -0.83)
				holder.add_child(tip)
			var shield := _make_cylinder(0.26, 0.26, 0.06, _mat_gold_accent)
			shield.rotation_degrees.x = 90.0
			shield.position = Vector3(0.92, TILE_THICKNESS + 0.38, -0.78)
			holder.add_child(shield)
		"tile_room_03":
			var shelf := _make_box(Vector3(1.18, 0.84, 0.30), _mat_wood_prop)
			shelf.position = Vector3(0.0, TILE_THICKNESS + 0.42, 0.96)
			holder.add_child(shelf)
			var desk := _make_box(Vector3(0.78, 0.38, 0.50), _mat_wood_prop)
			desk.position = Vector3(-0.75, TILE_THICKNESS + 0.19, -0.58)
			holder.add_child(desk)
			var tome := _make_box(Vector3(0.28, 0.07, 0.22), _mat_gold_accent)
			tome.position = Vector3(-0.75, TILE_THICKNESS + 0.41, -0.58)
			holder.add_child(tome)
		"tile_room_04":
			var rim := _make_torus(0.56, 0.76, _mat_wall_stone)
			rim.position = Vector3(0.0, TILE_THICKNESS + 0.14, 0.0)
			holder.add_child(rim)
			if side_key == "side_a":
				var water := _make_cylinder(0.62, 0.62, 0.18, _mat_water)
				water.position = Vector3(0.0, TILE_THICKNESS + 0.10, 0.0)
				holder.add_child(water)
				var spout := _make_cylinder(0.11, 0.16, 0.54, _mat_wall_stone)
				spout.position = Vector3(0.0, TILE_THICKNESS + 0.27, 0.0)
				holder.add_child(spout)
		_:
			var chest := _make_box(Vector3(0.58, 0.30, 0.40), _mat_wood_prop)
			chest.position = Vector3(0.86, TILE_THICKNESS + 0.15, -0.86)
			holder.add_child(chest)
			# Rounded domed chest lid!
			var lid := _make_capsule(0.20, 0.58, _mat_wood_prop)
			lid.rotation_degrees.z = 90.0
			lid.position = Vector3(0.86, TILE_THICKNESS + 0.30, -0.86)
			holder.add_child(lid)
			var clasp := _make_box(Vector3(0.14, 0.14, 0.44), _mat_gold_accent)
			clasp.position = Vector3(0.86, TILE_THICKNESS + 0.26, -0.86)
			holder.add_child(clasp)


func _spawn_sculpted_hero_miniature(coords: Vector2i, slot_idx: int, player: Dictionary, is_active_turn: bool) -> void:
	var offsets: Array[Vector3] = [
		Vector3(-0.82, 0.0, -0.56),
		Vector3(0.82, 0.0, -0.56),
		Vector3(-0.82, 0.0, 0.68),
		Vector3(0.82, 0.0, 0.68),
		Vector3(0.0, 0.0, -0.88),
		Vector3(0.0, 0.0, 0.88)
	]
	var off := offsets[slot_idx % offsets.size()]
	var pawn := Node3D.new()
	pawn.position = Vector3(float(coords.x) * CELL_SIZE, TILE_THICKNESS, float(coords.y) * CELL_SIZE) + off
	pawn.rotation_degrees.y = 24.0 if slot_idx % 2 == 0 else -24.0
	_tokens_root.add_child(pawn)

	var p_col := _resolve_color(str(player.get("color_id", "amber")))
	var mat_coat := StandardMaterial3D.new()
	mat_coat.albedo_color = p_col
	mat_coat.roughness = 0.36

	var mat_cloak := StandardMaterial3D.new()
	mat_cloak.albedo_color = p_col.darkened(0.30)
	mat_cloak.roughness = 0.55

	var mat_skin := StandardMaterial3D.new()
	mat_skin.albedo_color = Color(0.96, 0.81, 0.69)
	mat_skin.roughness = 0.58

	var mat_dark := StandardMaterial3D.new()
	mat_dark.albedo_color = Color(0.13, 0.11, 0.12)
	mat_dark.roughness = 0.4

	# 1. Sculpted Collectible Miniature Pedestal with Molded Torus Rim
	var base_disc := _make_cylinder(0.42, 0.48, 0.10, _mat_wall_stone)
	base_disc.position = Vector3(0.0, 0.05, 0.0)
	pawn.add_child(base_disc)

	var base_rim := _make_torus(0.38, 0.49, _mat_gold_accent if is_active_turn else _mat_wall_trim)
	base_rim.position = Vector3(0.0, 0.08, 0.0)
	pawn.add_child(base_rim)

	# 2. Articulated Organic Legs & Rounded Boots (CapsuleMesh instead of blocky boxes!)
	for lx in [-0.11, 0.11]:
		var leg := _make_capsule(0.068, 0.26, _mat_wood_prop)
		leg.position = Vector3(lx, 0.22, 0.0)
		pawn.add_child(leg)
		var foot := _make_capsule(0.065, 0.18, _mat_wood_prop)
		foot.rotation_degrees.x = 90.0
		foot.position = Vector3(lx, 0.14, 0.05)
		pawn.add_child(foot)

	# 3. Sculpted Organic Torso + Torus Belt + Flowing Prism Cloak
	var torso := _make_capsule(0.20, 0.52, mat_coat)
	torso.position = Vector3(0.0, 0.49, 0.0)
	pawn.add_child(torso)

	var belt := _make_torus(0.17, 0.24, _mat_wood_prop)
	belt.position = Vector3(0.0, 0.39, 0.0)
	pawn.add_child(belt)

	var buckle := _make_box(Vector3(0.09, 0.08, 0.05), _mat_gold_accent)
	buckle.position = Vector3(0.0, 0.39, 0.22)
	pawn.add_child(buckle)

	var cape := _make_prism(Vector3(0.46, 0.54, 0.14), mat_cloak)
	cape.position = Vector3(0.0, 0.45, -0.19)
	cape.rotation_degrees = Vector3(16.0, 0.0, 180.0)
	pawn.add_child(cape)

	# 4. Articulated Capsule Arms, Rounded Pauldrons & Gloved Hands
	var seat := int(player.get("seat", 0))
	for sx in [-1.0, 1.0]:
		var pauldron := _make_sphere(0.115, _mat_iron_prop if seat % 3 == 0 else mat_coat)
		pauldron.scale = Vector3(1.1, 0.85, 1.1)
		pauldron.position = Vector3(sx * 0.23, 0.65, 0.0)
		pawn.add_child(pauldron)

		var arm := _make_capsule(0.058, 0.28, mat_coat)
		arm.position = Vector3(sx * 0.26, 0.54, 0.07)
		arm.rotation_degrees = Vector3(-28.0, 0.0, -sx * 18.0)
		pawn.add_child(arm)

		var hand := _make_sphere(0.068, mat_skin)
		hand.position = Vector3(sx * 0.29, 0.45, 0.16)
		pawn.add_child(hand)

	# 5. Expressive Stylized Head, Brows & Eyes
	var head := _make_sphere(0.20, mat_skin)
	head.position = Vector3(0.0, 0.86, 0.02)
	pawn.add_child(head)

	for ex in [-0.072, 0.072]:
		var eye := _make_sphere(0.030, mat_dark)
		eye.position = Vector3(ex, 0.87, 0.195)
		pawn.add_child(eye)
		var brow := _make_box(Vector3(0.06, 0.018, 0.02), _mat_wood_prop)
		brow.position = Vector3(ex, 0.915, 0.19)
		brow.rotation_degrees.z = -8.0 if ex < 0 else 8.0
		pawn.add_child(brow)

	# 6. Class-Specific Sculpted Weapons & Headgear
	if seat % 3 == 0:
		# Paladin Knight: Rounded Dome Greathelm + Visor Slit + Swept Plume + Heraldic Kite Shield + Pointed Broadsword
		var dome := _make_sphere(0.215, _mat_iron_prop)
		dome.position = Vector3(0.0, 0.90, 0.01)
		pawn.add_child(dome)
		var visor := _make_torus(0.16, 0.23, _mat_iron_prop)
		visor.position = Vector3(0.0, 0.88, 0.02)
		visor.rotation_degrees.x = 12.0
		pawn.add_child(visor)
		var crest := _make_prism(Vector3(0.09, 0.26, 0.34), _mat_gold_accent)
		crest.position = Vector3(0.0, 1.12, -0.02)
		pawn.add_child(crest)

		# Heraldic Heater/Kite Shield (Domed front + Prism lower point + Gold trim)
		var shield_top := _make_box(Vector3(0.06, 0.24, 0.28), _mat_gold_accent)
		shield_top.position = Vector3(-0.32, 0.53, 0.16)
		shield_top.rotation_degrees.y = 22.0
		pawn.add_child(shield_top)
		var shield_tip := _make_prism(Vector3(0.28, 0.20, 0.06), _mat_gold_accent)
		shield_tip.position = Vector3(-0.32, 0.32, 0.16)
		shield_tip.rotation_degrees = Vector3(0.0, 112.0, 180.0)
		pawn.add_child(shield_tip)

		# Broadsword with pommel, crossguard & pointed Prism tip
		var pommel := _make_sphere(0.045, _mat_gold_accent)
		pommel.position = Vector3(0.30, 0.39, 0.17)
		pawn.add_child(pommel)
		var guard := _make_capsule(0.028, 0.22, _mat_gold_accent)
		guard.rotation_degrees.z = 90.0
		guard.position = Vector3(0.30, 0.51, 0.17)
		pawn.add_child(guard)
		var blade := _make_box(Vector3(0.075, 0.44, 0.026), _mat_iron_prop)
		blade.position = Vector3(0.30, 0.74, 0.17)
		pawn.add_child(blade)
		var blade_tip := _make_prism(Vector3(0.075, 0.14, 0.026), _mat_iron_prop)
		blade_tip.position = Vector3(0.30, 1.03, 0.17)
		pawn.add_child(blade_tip)

	elif seat % 3 == 1:
		# Archmage: Sculpted Torus Hat Brim + Tilted Cone + Beard + Orbiting Ring Staff
		var beard := _make_prism(Vector3(0.16, 0.20, 0.10), _mat_wall_trim)
		beard.position = Vector3(0.0, 0.74, 0.16)
		beard.rotation_degrees.z = 180.0
		pawn.add_child(beard)

		var brim := _make_cylinder(0.37, 0.39, 0.03, mat_coat)
		brim.position = Vector3(0.0, 0.98, 0.01)
		brim.rotation_degrees.x = -6.0
		pawn.add_child(brim)
		var band := _make_torus(0.17, 0.23, _mat_gold_accent)
		band.position = Vector3(0.0, 1.01, 0.01)
		pawn.add_child(band)
		var cone_low := _make_cylinder(0.11, 0.21, 0.24, mat_coat)
		cone_low.position = Vector3(0.0, 1.13, -0.01)
		cone_low.rotation_degrees.x = -8.0
		pawn.add_child(cone_low)
		var cone_tip := _make_cylinder(0.015, 0.11, 0.24, mat_coat)
		cone_tip.position = Vector3(0.0, 1.33, -0.06)
		cone_tip.rotation_degrees.x = -22.0
		pawn.add_child(cone_tip)

		var staff := _make_capsule(0.032, 0.98, _mat_wood_prop)
		staff.position = Vector3(0.31, 0.56, 0.16)
		pawn.add_child(staff)
		var halo_ring := _make_torus(0.09, 0.13, _mat_gold_accent)
		halo_ring.rotation_degrees.x = 90.0
		halo_ring.position = Vector3(0.31, 1.08, 0.16)
		pawn.add_child(halo_ring)
		var orb := _make_sphere(0.075, _mat_glow_arch)
		orb.position = Vector3(0.31, 1.08, 0.16)
		pawn.add_child(orb)

	else:
		# Woodland Ranger: Sculpted Cowl + Swept Feather + Curved Recurve Bow + Arrow Quiver
		var hood := _make_sphere(0.225, mat_coat)
		hood.position = Vector3(0.0, 0.89, -0.02)
		pawn.add_child(hood)
		var feather := _make_prism(Vector3(0.05, 0.26, 0.10), _mat_gold_accent)
		feather.position = Vector3(0.17, 1.06, -0.02)
		feather.rotation_degrees.z = -24.0
		pawn.add_child(feather)

		var bow_arc := _make_torus(0.20, 0.24, _mat_wood_prop)
		bow_arc.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		bow_arc.position = Vector3(-0.31, 0.54, 0.16)
		pawn.add_child(bow_arc)

		var quiver := _make_capsule(0.07, 0.38, _mat_wood_prop)
		quiver.position = Vector3(0.14, 0.56, -0.23)
		quiver.rotation_degrees.z = -18.0
		pawn.add_child(quiver)

	var tag := _make_world_label(
		"[%s] Ур.%d" % [str(player.get("marker", "A")), int(player.get("level", 1))],
		Color(1.0, 0.92, 0.52) if is_active_turn else Color(0.92, 0.95, 1.0),
		0.0078
	)
	tag.position = Vector3(0.0, 1.58, 0.0)
	pawn.add_child(tag)


func _spawn_sculpted_monster_miniature(coords: Vector2i, card_id: String, title: String, power: int) -> void:
	var mob := Node3D.new()
	mob.position = Vector3(float(coords.x) * CELL_SIZE, TILE_THICKNESS, float(coords.y) * CELL_SIZE)
	_tokens_root.add_child(mob)

	var mat_crimson := StandardMaterial3D.new()
	mat_crimson.albedo_color = Color(0.82, 0.20, 0.18)
	mat_crimson.metallic = 0.48
	mat_crimson.roughness = 0.30

	var base_disc := _make_cylinder(0.50, 0.56, 0.10, _mat_wall_stone)
	base_disc.position = Vector3(0.0, 0.05, 0.0)
	mob.add_child(base_disc)
	var base_rim := _make_torus(0.46, 0.57, mat_crimson)
	base_rim.position = Vector3(0.0, 0.08, 0.0)
	mob.add_child(base_rim)

	if card_id == "card_iron_warden":
		# Sculpted Iron Warden Boss: Articulated Capsule Limbs, Torus Furnace Chest Ring, Curved Horns & Halberd!
		for lx in [-0.18, 0.18]:
			var leg := _make_capsule(0.11, 0.38, _mat_iron_prop)
			leg.position = Vector3(lx, 0.28, 0.0)
			mob.add_child(leg)
		var chest := _make_capsule(0.30, 0.68, _mat_iron_prop)
		chest.position = Vector3(0.0, 0.66, 0.0)
		mob.add_child(chest)
		var furnace_ring := _make_torus(0.12, 0.19, _mat_gold_accent)
		furnace_ring.rotation_degrees.x = 90.0
		furnace_ring.position = Vector3(0.0, 0.68, 0.27)
		mob.add_child(furnace_ring)
		var core := _make_sphere(0.13, _mat_glow_arch)
		core.position = Vector3(0.0, 0.68, 0.25)
		mob.add_child(core)

		for sx in [-1.0, 1.0]:
			var sh := _make_sphere(0.19, _mat_iron_prop)
			sh.position = Vector3(sx * 0.38, 0.88, 0.0)
			mob.add_child(sh)
			var spike := _make_prism(Vector3(0.10, 0.20, 0.10), _mat_gold_accent)
			spike.position = Vector3(sx * 0.42, 1.06, 0.0)
			spike.rotation_degrees.z = -sx * 18.0
			mob.add_child(spike)
			var arm := _make_capsule(0.10, 0.44, _mat_iron_prop)
			arm.position = Vector3(sx * 0.42, 0.64, 0.10)
			mob.add_child(arm)

		var head := _make_sphere(0.21, _mat_iron_prop)
		head.position = Vector3(0.0, 1.12, 0.02)
		mob.add_child(head)
		var visor_glow := _make_box(Vector3(0.22, 0.04, 0.06), _mat_glow_arch)
		visor_glow.position = Vector3(0.0, 1.13, 0.20)
		mob.add_child(visor_glow)
		for hx in [-1.0, 1.0]:
			var horn := _make_prism(Vector3(0.09, 0.30, 0.09), _mat_gold_accent)
			horn.position = Vector3(hx * 0.22, 1.30, 0.0)
			horn.rotation_degrees.z = -hx * 28.0
			mob.add_child(horn)
	else:
		# Sculpted Clockwork Beetle: Segmented Thorax + Wing Elytra Seam + Pincer Mandibles + Jointed Capsule Legs + Double-Ring Brass Key!
		var head_seg := _make_sphere(0.24, _mat_iron_prop)
		head_seg.position = Vector3(0.0, 0.30, 0.36)
		mob.add_child(head_seg)

		# Curved Pincer Mandibles
		for mx in [-1.0, 1.0]:
			var pincer := _make_prism(Vector3(0.09, 0.24, 0.07), _mat_gold_accent)
			pincer.position = Vector3(mx * 0.14, 0.26, 0.56)
			pincer.rotation_degrees = Vector3(78.0, -mx * 22.0, 0.0)
			mob.add_child(pincer)
			var eye := _make_sphere(0.055, _mat_glow_arch)
			eye.position = Vector3(mx * 0.13, 0.36, 0.50)
			mob.add_child(eye)

		# Armored Carapace Shell + Wing Seam
		var shell := _make_sphere(0.40, mat_crimson)
		shell.scale = Vector3(1.05, 0.78, 1.25)
		shell.position = Vector3(0.0, 0.36, -0.05)
		mob.add_child(shell)
		var wing_ridge := _make_capsule(0.03, 0.72, _mat_gold_accent)
		wing_ridge.rotation_degrees.x = 90.0
		wing_ridge.position = Vector3(0.0, 0.64, -0.05)
		mob.add_child(wing_ridge)

		# 6 Articulated Jointed Mechanical Legs
		for sx in [-1.0, 1.0]:
			for lz in [-0.26, -0.02, 0.22]:
				var femur := _make_capsule(0.038, 0.28, _mat_iron_prop)
				femur.position = Vector3(sx * 0.38, 0.30, lz)
				femur.rotation_degrees.z = -sx * 55.0
				mob.add_child(femur)
				var tibia := _make_capsule(0.032, 0.24, _mat_iron_prop)
				tibia.position = Vector3(sx * 0.50, 0.18, lz)
				tibia.rotation_degrees.z = -sx * 15.0
				mob.add_child(tibia)

		# Brass Wind-Up Key with real Torus Finger Loops!
		var key_stem := _make_cylinder(0.04, 0.04, 0.32, _mat_gold_accent)
		key_stem.position = Vector3(0.0, 0.74, -0.05)
		mob.add_child(key_stem)
		for kx in [-0.11, 0.11]:
			var loop := _make_torus(0.065, 0.11, _mat_gold_accent)
			loop.rotation_degrees.x = 90.0
			loop.position = Vector3(kx, 0.92, -0.05)
			mob.add_child(loop)

	var lbl := _make_world_label("%s (Сила %d)" % [title, power], Color(1.0, 0.68, 0.62), 0.0082)
	lbl.position = Vector3(0.0, 1.54, 0.0)
	mob.add_child(lbl)


static func _make_world_label(txt: String, col: Color, p_size: float = 0.008) -> Label3D:
	var lbl := Label3D.new()
	lbl.text = txt
	lbl.fixed_size = false
	lbl.pixel_size = p_size
	lbl.font_size = 38
	lbl.outline_size = 12
	lbl.outline_modulate = Color(0.08, 0.06, 0.05, 0.95)
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	lbl.modulate = col
	return lbl


static func _make_box(sz: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	return mi


static func _make_cylinder(r_top: float, r_bot: float, h: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r_top
	cm.bottom_radius = r_bot
	cm.height = h
	mi.mesh = cm
	mi.material_override = mat
	return mi


static func _make_sphere(rad: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = rad
	sm.height = rad * 2.0
	mi.mesh = sm
	mi.material_override = mat
	return mi


static func _make_capsule(rad: float, h: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = rad
	cm.height = h
	mi.mesh = cm
	mi.material_override = mat
	return mi


static func _make_torus(inner_r: float, outer_r: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = inner_r
	tm.outer_radius = outer_r
	tm.rings = 24
	tm.ring_segments = 16
	mi.mesh = tm
	mi.material_override = mat
	return mi


static func _make_prism(sz: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var pm := PrismMesh.new()
	pm.size = sz
	mi.mesh = pm
	mi.material_override = mat
	return mi


static func _resolve_color(color_id: String) -> Color:
	match color_id:
		"cobalt": return Color("#4a8fe7")
		"emerald": return Color("#44b77b")
		"crimson": return Color("#d9534f")
		"violet": return Color("#9b6bcc")
		"slate": return Color("#8395a7")
		_: return Color("#e09f3e")
