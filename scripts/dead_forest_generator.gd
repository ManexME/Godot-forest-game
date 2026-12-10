@tool
extends Node3D
## Dead Forest Path generator for Godot 4.7.
##
## 1. Create a Node3D and attach this script.
## 2. Drag the Mesh resource from your GLB MeshInstance3D into the
##    corresponding Mesh fields in the Inspector.
## 3. Press Generate in the Inspector.
##
## The scene creates:
##   - irregular terrain with broad bumps
##   - a winding, flattened dirt path
##   - MultiMesh trees, rocks, dead grass and stumps
##
## The generated nodes are named _Generated* so they are rebuilt cleanly.

@export_category("Generation")
@export var generate := false:
	set(value):
		generate = value
		if value and Engine.is_editor_hint():
			call_deferred("_generate")

@export var seed: int = 12345
@export var forest_width: float = 90.0
@export var forest_length: float = 220.0
@export var path_width: float = 4.8
@export var path_wander: float = 9.0
@export var path_segments: int = 28
@export var sun_light_energy: float = 1.15
@export var ambient_light_energy: float = 1.25
@export var scene_exposure: float = 1.1
@export var debug_disable_fog: bool = true
@export_category("Fog Corners")
## Coloca niebla volumétrica (FogVolume) cerca de las 4 esquinas del
## terreno, como en la escena anterior (BusStop). El camino central
## siempre queda despejado.
@export var build_fog_corners: bool = false
@export var fog_corner_volumes_per_corner: int = 6
@export var fog_corner_density_min: float = 0.08
@export var fog_corner_density_max: float = 0.24
## Radio de dispersión alrededor de cada esquina exacta.
@export var fog_corner_spread: float = 10.0

@export_category("Fog Path Bands")
## Bandas de niebla a ambos lados de TODO el camino (no solo las
## esquinas), que se vuelven más densas cuanto más cerca están de
## cualquiera de los dos extremos del bosque, para tapar el borde del
## mundo generado en vez de dejarlo a la vista.
@export var build_fog_path_bands: bool = true
@export var fog_band_sample_count: int = 22
@export_category("Terrain")
@export var terrain_resolution_x: int = 121
@export var terrain_resolution_z: int = 281
@export var terrain_height: float = 5.0
@export var terrain_noise_scale: float = 0.045
@export var path_flatten: float = 0.86
@export var terrain_material: Material
## Modo de prueba: usa un material blanco sin sombreado para aislar la geometria
## de cualquier problema de albedo/roughness/normal/AO. Desactivalo para ver
## la textura real una vez confirmada la geometria.
@export var debug_terrain_material: bool = false
@export var grass_rotation_offset_degrees: Vector3 = Vector3.ZERO

@export_category("Trees")
@export var tree_meshes: Array[Mesh] = []
@export var tree_count: int = 260
@export var tree_min_scale: float = 0.78
@export var tree_max_scale: float = 1.25
@export var tree_min_distance_from_path: float = 4.5
@export var tree_max_slope: float = 0.75
## Cuánto se hunde cada árbol en el suelo, en el MISMO ORDEN que
## 'Tree Meshes' (índice 0 = primer árbol de la lista, etc.). Deja el
## array más corto que Tree Meshes si el resto no necesita enterrarse
## (se asume 0 para los que falten).
@export var tree_ground_offsets: Array[float] = []

@export_category("Rocks")
@export var rock_mesh: Mesh
@export var rock_count: int = 320
@export var rock_min_scale: float = 0.25
@export var rock_max_scale: float = 1.15

@export_category("Dead Grass")
## Recomendado: arrastra aquí directamente el archivo .glb de la hierba
## (tal cual, sin convertir a .res). El script lo carga como escena y
## combina todas sus mallas con su jerarquía de transformaciones intacta,
## evitando el problema de extraer el Mesh a mano (que puede perder cómo
## se combinan varias briznas/piezas entre sí).
@export var grass_scene: PackedScene
## Alternativa antigua: un Mesh ya extraído a mano. Solo se usa si
## Grass Scene está vacío arriba.
@export var grass_mesh: Mesh
@export var grass_count: int = 110
@export var grass_min_scale: float = 0.45
@export var grass_max_scale: float = 1.0
## Color de la hierba (se pierde el material original al fusionar todas
## las piezas del .glb en una sola malla, así que se aplica uno plano).
@export var grass_color: Color = Color("#b8952f")
@export var grass_roughness: float = 1.0

@export_category("Stumps")
@export var stump_mesh: Mesh
@export var stump_count: int = 28
@export var stump_min_scale: float = 0.65
@export var stump_max_scale: float = 1.15

@export_category("Fallen Trees")
@export var fallen_tree_mesh: Mesh
@export var fallen_tree_count: int = 18
@export var fallen_tree_min_scale: float = 0.75
@export var fallen_tree_max_scale: float = 1.35
@export var tree_min_tree_distance: float = 3.5
## Grosor (radio) del cilindro de colisión del tronco tumbado, antes de
## multiplicar por la escala aleatoria de cada instancia. Ajusta esto si
## te atraviesa el tronco o si la colisión es más gorda que la malla.
@export var fallen_tree_hitbox_radius: float = 0.4
## Longitud del cilindro de colisión (a lo largo del tronco).
@export var fallen_tree_hitbox_length: float = 3.0

@export_category("Runtime Scene Setup")
## Crea automáticamente cámara, luz de sol y entorno (niebla) al jugar.
## Desactívalo si prefieres colocarlos tú mismo a mano en la escena.
@export var build_environment_and_light: bool = true
## Crea automáticamente un CharacterBody3D con Player.gd y su cámara.
## Si lo desactivas pero build_environment_and_light sigue activo,
## se crea una cámara fija en su lugar para que la escena no salga en negro/azul.
@export var build_player: bool = true
## Solo importan X y Z: la altura (Y) se calcula automáticamente según el
## terreno generado en ese punto, para no aparecer enterrado en el suelo.
@export var player_spawn_position: Vector3 = Vector3(0, 1.0, 0.0)
## Margen por encima del suelo al calcular la altura de aparición. Se
## mantiene MUY pequeño a propósito: el trimesh de colisión, recién creado
## por código, puede dar normales de contacto erróneas ("pared fantasma")
## si el jugador cae con algo de velocidad antes de tocarlo. Cuanto más
## cerca del suelo aparezca sin caer nada, menos probable es que pase.
@export var player_spawn_height_offset: float = 0.08
## Radio alrededor del punto de aparición donde NO se coloca ningún objeto
## (árbol, roca, tocón, tronco caído), para que el jugador nunca aparezca
## empotrado dentro de una de sus colisiones.
@export var player_spawn_clear_radius: float = 4.0

@export_category("Collision")
## Colisión del suelo (trimesh, sigue exactamente el relieve generado).
## Sin esto el jugador cae al vacío.
@export var build_terrain_collision: bool = true
## Colisión sencilla (cilindros) para árboles, rocas, tocones y troncos
## caídos, para que no se pueda atravesar todo caminando.
@export var build_object_collision: bool = true

var _rng := RandomNumberGenerator.new()
var _noise := FastNoiseLite.new()
var _path_points := PackedVector3Array()

func _ready() -> void:
	if Engine.is_editor_hint():
		return

	_setup_generation_state()
	_generate()
	_build_runtime_extras()

func _setup_generation_state() -> void:
	if _rng == null:
		_rng = RandomNumberGenerator.new()
	if _noise == null:
		_noise = FastNoiseLite.new()

	_rng.seed = seed
	_noise.seed = seed
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = terrain_noise_scale
	_noise.fractal_octaves = 4
	_noise.fractal_gain = 0.52
	_noise.fractal_lacunarity = 2.0

	_build_path()  # rellena _path_points, imprescindible para _terrain_height()

func _process(_delta: float) -> void:
	if Engine.is_editor_hint() and generate:
		generate = false
		call_deferred("_generate")

func _generate() -> void:
	_setup_generation_state()
	_clear_generated()
	_build_terrain()

	var tree_placed_positions: Array[Vector2] = []
	if not tree_meshes.is_empty():
		var valid_meshes = tree_meshes.filter(func(m): return m != null)
		if not valid_meshes.is_empty():
			var count_per_mesh := int(tree_count / valid_meshes.size())
			for i in range(valid_meshes.size()):
				var tree_offset := tree_ground_offsets[i] if i < tree_ground_offsets.size() else 0.0
				_build_multimesh("Trees_" + str(i), valid_meshes[i], count_per_mesh, tree_min_scale, tree_max_scale, tree_min_distance_from_path, 1001 + i, tree_placed_positions, 0.35, 3.5, tree_offset)
	if rock_mesh:
		_build_multimesh("Rocks", rock_mesh, rock_count, rock_min_scale, rock_max_scale, 0.0, 2002, [], 0.5, 0.6)
	var resolved_grass_mesh: Mesh = null
	if grass_scene:
		resolved_grass_mesh = _mesh_from_scene(grass_scene)
	elif grass_mesh:
		resolved_grass_mesh = grass_mesh
	if resolved_grass_mesh:
		_build_multimesh("DeadGrass", resolved_grass_mesh, grass_count, grass_min_scale, grass_max_scale, 0.0, 3003)
	if stump_mesh:
		_build_multimesh("Stumps", stump_mesh, stump_count, stump_min_scale, stump_max_scale, path_width + 1.0, 4004, [], 0.4, 0.7)
	if fallen_tree_mesh:
		_build_multimesh("FallenTrees", fallen_tree_mesh, fallen_tree_count, fallen_tree_min_scale, fallen_tree_max_scale, 0.0, 5005, [], fallen_tree_hitbox_radius, fallen_tree_hitbox_length)

func _mesh_from_scene(scene: PackedScene) -> ArrayMesh:
	if scene == null:
		return null

	var root := scene.instantiate()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var found_any := false
	found_any = _append_meshes_recursive(root, Transform3D.IDENTITY, st) or found_any
	root.queue_free()

	if not found_any:
		push_warning("_mesh_from_scene: no se encontró ningún MeshInstance3D dentro de la escena.")
		return null

	st.generate_normals()
	return st.commit()

func _append_meshes_recursive(node: Node, parent_transform: Transform3D, st: SurfaceTool) -> bool:
	var found := false
	var local_transform := parent_transform
	if node is Node3D:
		local_transform = parent_transform * node.transform

	if node is MeshInstance3D and node.mesh:
		for surf_idx in range(node.mesh.get_surface_count()):
			st.append_from(node.mesh, surf_idx, local_transform)
			found = true

	for child in node.get_children():
		found = _append_meshes_recursive(child, local_transform, st) or found

	return found

func _clear_generated() -> void:
	for child in get_children():
		if child.name.begins_with("_Generated"):
			child.queue_free()

func _build_runtime_extras() -> void:
	if build_environment_and_light:
		_build_environment_and_light()
	if build_fog_corners:
		_build_fog_corners()
	if build_fog_path_bands:
		_build_fog_path_bands()
	if build_player:
		call_deferred("_build_player_and_camera")
	elif build_environment_and_light:
		_build_static_camera()

func _build_environment_and_light() -> void:
	if has_node("_GeneratedWorldEnvironment"):
		return

	var env := WorldEnvironment.new()
	env.name = "_GeneratedWorldEnvironment"
	env.environment = Environment.new()

	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#85827a")
	sky_mat.sky_horizon_color = Color("#b0aa98")
	sky_mat.ground_bottom_color = Color("#625e50")
	sky_mat.ground_horizon_color = Color("#918a75")
	sky.sky_material = sky_mat

	env.environment.sky = sky
	env.environment.background_mode = Environment.BG_SKY

	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color("#9a957f")
	env.environment.ambient_light_energy = ambient_light_energy

	if debug_disable_fog:
		env.environment.fog_enabled = false
	else:
		env.environment.fog_enabled = true

	# La niebla volumétrica (FogVolume, las cajas de niebla de las
	# esquinas) es un sistema aparte de la niebla atmosférica de arriba.
	# La activamos siempre, con densidad global casi nula, para que solo
	# se vea la niebla "de verdad" allí donde coloquemos un FogVolume,
	# no por toda la escena.
	env.environment.volumetric_fog_enabled = true
	env.environment.volumetric_fog_density = 0.0
	# Por defecto Godot solo calcula la niebla volumétrica hasta 64
	# unidades de la cámara. El bosque es más largo que eso, así que sin
	# subir esto las esquinas del fondo quedan fuera de rango y la niebla
	# que coloquemos ahí nunca llega a calcularse ni verse.
	env.environment.volumetric_fog_length = maxf(forest_width, forest_length) * 0.8

	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.environment.tonemap_exposure = scene_exposure

	add_child(env)
	_set_owner(env)

	var sun := DirectionalLight3D.new()
	sun.name = "_GeneratedSun"
	sun.rotation_degrees = Vector3(-45, -40, 0)
	sun.light_color = Color("#fff3d5")
	sun.light_energy = sun_light_energy
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0

	add_child(sun)
	_set_owner(sun)

func _build_fog_corners() -> void:
	if has_node("_GeneratedFogCorners"):
		return

	var fog_root := Node3D.new()
	fog_root.name = "_GeneratedFogCorners"
	add_child(fog_root)
	_set_owner(fog_root)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed + 9009

	var half_w := forest_width * 0.5
	var half_l := forest_length * 0.5
	var corners: Array[Vector2] = [
		Vector2(-half_w, -half_l),
		Vector2(half_w, -half_l),
		Vector2(-half_w, half_l),
		Vector2(half_w, half_l),
	]

	for corner in corners:
		for i in range(fog_corner_volumes_per_corner):
			var offset := Vector2(
				rng.randf_range(-fog_corner_spread, fog_corner_spread),
				rng.randf_range(-fog_corner_spread, fog_corner_spread)
			)
			var pos2 := corner + offset

			# No invadir el camino central, igual que en BusStop.
			var path_x := _path_x_at_z(pos2.y)
			if absf(pos2.x - path_x) < path_width * 1.5:
				continue

			var size := Vector3(
				rng.randf_range(10.0, 18.0),
				rng.randf_range(6.0, 10.0),
				rng.randf_range(10.0, 18.0)
			)
			var pos := Vector3(pos2.x, rng.randf_range(1.0, 4.0), pos2.y)
			var density := rng.randf_range(fog_corner_density_min, fog_corner_density_max)
			_add_fog_volume(fog_root, pos, size, density, rng)

	print("[Fog debug] volúmenes de niebla creados: ", fog_root.get_child_count(),
		" | esquinas de referencia: ", corners,
		" | volumetric_fog_length=", get_node("_GeneratedWorldEnvironment").environment.volumetric_fog_length if has_node("_GeneratedWorldEnvironment") else "N/A")

func _add_fog_volume(parent: Node, pos: Vector3, size: Vector3, density: float, rng: RandomNumberGenerator) -> void:
	var fog := FogVolume.new()
	fog.name = "FogVolume"
	fog.size = size
	fog.position = pos
	fog.rotation = Vector3(
		rng.randf_range(-0.1, 0.1),
		rng.randf_range(0.0, TAU),
		rng.randf_range(-0.1, 0.1)
	)

	var fog_mat := FogMaterial.new()
	fog_mat.density = density
	fog_mat.albedo = Color("#b4b8b6")
	fog_mat.emission = Color("#999d9a")
	fog_mat.edge_fade = rng.randf_range(0.65, 1.0)
	fog.material = fog_mat

	parent.add_child(fog)
	_set_owner(fog)

func _build_fog_path_bands() -> void:
	if has_node("_GeneratedFogBands"):
		return

	var fog_root := Node3D.new()
	fog_root.name = "_GeneratedFogBands"
	add_child(fog_root)
	_set_owner(fog_root)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed + 7007

	var half_l := forest_length * 0.5

	for i in range(fog_band_sample_count):
		var t := float(i) / float(fog_band_sample_count - 1)
		var z := lerpf(-half_l, half_l, t)
		var path_x := _path_x_at_z(z)

		# 0 en el centro del bosque, 1 en cualquiera de los dos extremos:
		# así la niebla se cierra progresivamente en ambas puntas del
		# camino, no solo en una (a diferencia de BusStop, aquí el
		# camino tiene dos finales, no uno).
		var edge_t := absf(z) / half_l
		var distance_factor := smoothstep(0.0, 1.0, edge_t)

		for side in [-1.0, 1.0]:
			_add_fog_strip(fog_root, rng, path_x + side * 8.0, z, 6.0, 8.0, 8.0, lerpf(0.02, 0.10, distance_factor))
			_add_fog_strip(fog_root, rng, path_x + side * 14.0, z, 7.0, 10.0, 9.0, lerpf(0.06, 0.22, distance_factor))
			_add_fog_strip(fog_root, rng, path_x + side * 22.0, z, 9.0, 13.0, 11.0, lerpf(0.14, 0.42, distance_factor))

func _add_fog_strip(parent: Node, rng: RandomNumberGenerator, x: float, z: float, width: float, height: float, depth: float, density: float) -> void:
	var final_x := x + rng.randf_range(-1.0, 1.0)
	var final_z := z + rng.randf_range(-1.5, 1.5)
	var final_width := width * rng.randf_range(0.85, 1.15)
	var final_height := height * rng.randf_range(0.85, 1.15)
	var final_depth := depth * rng.randf_range(0.85, 1.15)

	# No invadir el camino: comprobamos la distancia real al camino en
	# ESTA z concreta, no en la z original de la banda.
	var path_x := _path_x_at_z(final_z)
	var fog_half_width := final_width * 0.5
	var distance_to_path := absf(final_x - path_x)
	if distance_to_path - fog_half_width < path_width * 1.2:
		return

	var pos := Vector3(final_x, rng.randf_range(1.0, 4.0), final_z)
	var size := Vector3(final_width, final_height, final_depth)
	_add_fog_volume(parent, pos, size, density, rng)

func _build_player_and_camera() -> void:
	if has_node("_GeneratedPlayer"):
		return

	var player := CharacterBody3D.new()
	player.name = "_GeneratedPlayer"
	var player_script := load("res://scripts/Player.gd")

	if player_script == null:
		push_error("No se pudo cargar res://scripts/Player.gd")
	else:
		player.set_script(player_script)

	var safe_spot := _find_safe_spawn_point(player_spawn_position.z)
	var spawn_x: float = safe_spot.x
	var spawn_z: float = safe_spot.y
	var ground_y := _terrain_height(spawn_x, spawn_z)
	player.position = Vector3(spawn_x, ground_y + player_spawn_height_offset, spawn_z)

	# Muy tolerante con pendientes: la colisión usa cada triángulo "en
	# crudo" (sin suavizar), así que puede parecer más inclinada que la
	# superficie visual suavizada.
	# 85° era demasiado permisivo: convertía caras casi verticales del
	# terreno (crestas/desniveles reales, no un bug) en "suelo válido",
	# lo que pegaba al jugador contra ellas (velocity.y se fijaba a -0.2
	# en vez de dejar caer la gravedad de verdad). Con un ángulo más
	# razonable, esas caras cuentan como pared y la gravedad lo aparta
	# de forma natural en vez de quedar clavado.
	player.floor_max_angle = deg_to_rad(55.0)
	player.floor_snap_length = 0.3

	add_child(player)

	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.height = 1.75
	capsule.radius = 0.35
	collider.shape = capsule
	collider.position.y = 0.9
	player.add_child(collider)

	var camera := Camera3D.new()
	camera.name = "Camera3D"
	camera.position = Vector3(0, 1.58, 0)
	camera.current = true
	player.add_child(camera)

	_set_owner(player)
	_set_owner(collider)
	_set_owner(camera)

func _build_static_camera() -> void:
	if has_node("_GeneratedCamera"):
		return

	var camera := Camera3D.new()
	camera.name = "_GeneratedCamera"
	var spawn_x := _path_x_at_z(player_spawn_position.z)
	var spawn_y := _terrain_height(spawn_x, player_spawn_position.z) + player_spawn_height_offset + 0.5
	camera.position = Vector3(spawn_x, spawn_y, player_spawn_position.z)
	camera.current = true
	add_child(camera)
	_set_owner(camera)

func _path_x_at_z(z: float) -> float:
	var half_z := forest_length * 0.5
	var t := clampf((z + half_z) / forest_length, 0.0, 1.0)
	var x := sin(t * PI * 1.65 + 0.35) * path_wander
	x += sin(t * PI * 4.2 + 1.7) * path_wander * 0.24
	return x

## Busca un punto sobre el camino, cerca de preferred_z, donde la pendiente
## real del terreno sea baja. Evita spawnear justo en un desnivel/grieta
## puntual del terreno generado (puede pasar en cualquier semilla): probamos
## primero el punto exacto pedido, y si está empinado, vamos alternando hacia
## delante y hacia atrás a lo largo del camino hasta encontrar uno tranquilo.
func _find_safe_spawn_point(preferred_z: float, max_search_range: float = 40.0, step: float = 2.0) -> Vector2:
	const SAFE_SLOPE_THRESHOLD := 0.35  # generoso: los árboles ya evitan pendientes > 0.75

	var offsets: Array[float] = [0.0]
	var d := step
	while d <= max_search_range:
		offsets.append(d)
		offsets.append(-d)
		d += step

	var half_z := forest_length * 0.5
	for offset in offsets:
		var z: float = clampf(preferred_z + offset, -half_z + 5.0, half_z - 5.0)
		var x := _path_x_at_z(z)
		if _estimate_slope(x, z) < SAFE_SLOPE_THRESHOLD:
			return Vector2(x, z)

	push_warning("_find_safe_spawn_point: no se encontró ningún punto con pendiente segura cerca de z=%s; usando el punto original sin garantías." % preferred_z)
	return Vector2(_path_x_at_z(preferred_z), preferred_z)

func _build_path() -> void:
	var points := PackedVector3Array()
	var half_z := forest_length * 0.5

	for i in range(path_segments + 1):
		var t := float(i) / float(path_segments)
		var z := lerpf(-half_z, half_z, t)

		var x := sin(t * PI * 1.65 + 0.35) * path_wander
		x += sin(t * PI * 4.2 + 1.7) * path_wander * 0.24
		points.append(Vector3(x, 0.0, z))

	_path_points = points

func _path_info(x: float, z: float) -> Dictionary:
	var best_dist := INF
	var best_t := 0.0

	for i in range(_path_points.size() - 1):
		var a := _path_points[i]
		var b := _path_points[i + 1]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ap := Vector2(x - a.x, z - a.z)
		var denom := maxf(ab.length_squared(), 0.0001)
		var u := clampf(ap.dot(ab) / denom, 0.0, 1.0)
		var q := Vector2(a.x, a.z) + ab * u
		var d := Vector2(x, z).distance_to(q)

		if d < best_dist:
			best_dist = d
			best_t = (float(i) + u) / float(_path_points.size() - 1)

	return {"distance": best_dist, "t": best_t}

func _terrain_height(x: float, z: float) -> float:
	var n := _noise.get_noise_2d(x, z)
	var h := n * terrain_height

	var info := _path_info(x, z)
	var d: float = info.distance

	var flatten_radius := path_width * 2.4
	if d < flatten_radius:
		var k := smoothstep(flatten_radius, 0.0, d) * path_flatten
		h = lerp(h, 0.0, k)

	var bump_a := sin(x * 0.075 + seed * 0.013) * cos(z * 0.052)
	var bump_b := sin(x * 0.18 - z * 0.031) * 0.35
	h += (bump_a * 0.65 + bump_b) * terrain_height * 0.22

	return h

func _build_terrain() -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	for z_i in range(terrain_resolution_z):
		var tz := float(z_i) / float(terrain_resolution_z - 1)
		var z := lerpf(-forest_length * 0.5, forest_length * 0.5, tz)

		for x_i in range(terrain_resolution_x):
			var tx := float(x_i) / float(terrain_resolution_x - 1)
			var x := lerpf(-forest_width * 0.5, forest_width * 0.5, tx)
			var y := _terrain_height(x, z)

			verts.append(Vector3(x, y, z))
			uvs.append(Vector2(tx * forest_width / 10.0, tz * forest_length / 10.0))

			var d: float = _path_info(x, z).distance
			var path_mask := 1.0 - clampf(d / (path_width * 1.8), 0.0, 1.0)
			colors.append(Color(path_mask, 0.0, 0.0, 1.0))

	for z_i in range(terrain_resolution_z - 1):
		for x_i in range(terrain_resolution_x - 1):
			var a := z_i * terrain_resolution_x + x_i
			var b := a + 1
			var c := a + terrain_resolution_x
			var d := c + 1
			indices.append_array([a, c, b, b, c, d])

	normals.resize(verts.size())
	for i in range(normals.size()):
		normals[i] = Vector3.ZERO

	for i in range(0, indices.size(), 3):
		var ia := indices[i]
		var ib := indices[i + 1]
		var ic := indices[i + 2]
		var n := (verts[ib] - verts[ia]).cross(verts[ic] - verts[ia]).normalized()
		normals[ia] += n
		normals[ib] += n
		normals[ic] += n

	for i in range(normals.size()):
		normals[i] = normals[i].normalized()

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var terrain := MeshInstance3D.new()
	terrain.name = "_GeneratedTerrain"
	terrain.mesh = mesh
	if terrain_material:
		var mat := terrain_material.duplicate()
		if mat is StandardMaterial3D:
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat.vertex_color_use_as_albedo = false
			mat.albedo_color = Color("#b8ae95")
			mat.roughness = 0.95
		terrain.material_override = mat
	elif debug_terrain_material:
		var debug_mat := StandardMaterial3D.new()
		debug_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		debug_mat.albedo_color = Color.WHITE
		debug_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		terrain.material_override = debug_mat
	add_child(terrain)
	_set_owner(terrain)

	if build_terrain_collision:
		_build_terrain_collision(mesh)

func _build_terrain_collision(_mesh: ArrayMesh) -> void:
	# HeightMapShape3D en vez de un trimesh (ConcavePolygonShape3D): el
	# trimesh tiene costuras internas entre triángulos vecinos donde el
	# motor de física puede calcular mal la normal de contacto y generar
	# una "pared fantasma" perfectamente vertical en cualquier punto del
	# terreno (el bug que veíamos: normal=(0,0,1), ángulo=90°, atascando
	# al jugador). HeightMapShape3D es una función de altura continua,
	# sin esas costuras, así que no puede darse ese problema.
	var body := StaticBody3D.new()
	body.name = "_GeneratedTerrainBody"

	var shape := HeightMapShape3D.new()
	shape.map_width = terrain_resolution_x
	shape.map_depth = terrain_resolution_z

	var heights := PackedFloat32Array()
	heights.resize(terrain_resolution_x * terrain_resolution_z)
	for z_i in range(terrain_resolution_z):
		var tz := float(z_i) / float(terrain_resolution_z - 1)
		var z := lerpf(-forest_length * 0.5, forest_length * 0.5, tz)
		for x_i in range(terrain_resolution_x):
			var tx := float(x_i) / float(terrain_resolution_x - 1)
			var x := lerpf(-forest_width * 0.5, forest_width * 0.5, tx)
			heights[z_i * terrain_resolution_x + x_i] = _terrain_height(x, z)
	shape.map_data = heights

	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)

	# HeightMapShape3D asume 1 unidad de separación entre muestras; hay
	# que escalar el cuerpo para que las (terrain_resolution_x-1) x
	# (terrain_resolution_z-1) celdas ocupen exactamente forest_width x
	# forest_length, igual que la malla visual.
	body.scale = Vector3(
		forest_width / float(terrain_resolution_x - 1),
		1.0,
		forest_length / float(terrain_resolution_z - 1)
	)

	add_child(body)
	_set_owner(body)
	_set_owner(collider)

func _build_multimesh(
	node_name: String,
	source_mesh: Mesh,
	count: int,
	min_scale: float,
	max_scale: float,
	min_path_distance: float,
	local_seed: int,
	placed_positions_ref: Array[Vector2] = [],
	collision_radius: float = 0.0,
	collision_height: float = 0.0,
	ground_offset: float = 0.0
) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = source_mesh

	var local_rng := RandomNumberGenerator.new()
	local_rng.seed = seed + local_seed

	var placed := 0
	var attempts := 0
	var max_attempts := maxf(count * 50, 100)

	mm.instance_count = count

	var wants_collision := build_object_collision and collision_radius > 0.0
	var collision_body: StaticBody3D = null
	if wants_collision:
		collision_body = StaticBody3D.new()
		collision_body.name = "_Generated" + node_name + "Body"

	var grass_correction := Basis.from_euler(Vector3(
		deg_to_rad(grass_rotation_offset_degrees.x),
		deg_to_rad(grass_rotation_offset_degrees.y),
		deg_to_rad(grass_rotation_offset_degrees.z)
	))

	while placed < count and attempts < max_attempts:
		attempts += 1

		var x := local_rng.randf_range(-forest_width * 0.5, forest_width * 0.5)
		var z := local_rng.randf_range(-forest_length * 0.5, forest_length * 0.5)

		var spawn_clear_center := Vector2(_path_x_at_z(player_spawn_position.z), player_spawn_position.z)
		if Vector2(x, z).distance_to(spawn_clear_center) < player_spawn_clear_radius:
			continue

		var info := _path_info(x, z)
		var dist: float = info.distance

		if node_name.begins_with("Trees") and dist < min_path_distance:
			continue
		if node_name == "Stumps" and dist < min_path_distance:
			continue

		if node_name.begins_with("Trees"):
			var candidate_pos := Vector2(x, z)
			var too_close := false
			for pos in placed_positions_ref:
				if candidate_pos.distance_to(pos) < tree_min_tree_distance:
					too_close = true
					break
			if too_close:
				continue

		if node_name == "Rocks" and dist < path_width * 0.48 and local_rng.randf() < 0.82:
			continue
		if node_name == "DeadGrass" and dist < path_width * 0.75:
			continue

		# ground_offset positivo = se hunde en el suelo esa cantidad
		# (útil cuando el origen de la malla no coincide con la base
		# visual del modelo, p. ej. un árbol que "flota" un poco).
		var y := _terrain_height(x, z) - ground_offset

		if node_name.begins_with("Trees"):
			var slope := _estimate_slope(x, z)
			if slope > tree_max_slope:
				continue

		var scale_value := local_rng.randf_range(min_scale, max_scale)

		var basis: Basis
		var placement_yaw := 0.0 # se reutiliza para orientar la colisión de FallenTrees

		if node_name == "DeadGrass":
			var grass_yaw := local_rng.randf_range(-PI, PI)
			basis = Basis(Vector3.UP, grass_yaw) * grass_correction
			basis = basis.scaled(Vector3.ONE * scale_value)

		elif node_name.begins_with("Trees"):
			var yaw := local_rng.randf_range(-PI, PI)
			basis = Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale_value)

			var lean_x := local_rng.randf_range(-0.035, 0.035)
			var lean_z := local_rng.randf_range(-0.035, 0.035)
			basis = Basis(Vector3(1, 0, 0), lean_x) \
				* Basis(Vector3(0, 0, 1), lean_z) \
				* basis

		elif node_name == "FallenTrees":
			placement_yaw = local_rng.randf_range(-PI, PI)
			basis = Basis(Vector3.UP, placement_yaw).scaled(Vector3.ONE * scale_value)

			var roll := local_rng.randf_range(-0.10, 0.10)
			basis = Basis(Vector3(0, 0, 1), roll) * basis

		else:
			var yaw := local_rng.randf_range(-PI, PI)
			basis = Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale_value)

		var tr := Transform3D(basis, Vector3(x, y, z))
		mm.set_instance_transform(placed, tr)

		var v := local_rng.randf_range(0.82, 1.18)
		mm.set_instance_color(placed, Color(v, v, v, 1.0))

		if node_name.begins_with("Trees"):
			placed_positions_ref.append(Vector2(x, z))

		if wants_collision:
			var col_shape := CylinderShape3D.new()
			col_shape.radius = collision_radius * scale_value
			col_shape.height = collision_height * scale_value
			var col := CollisionShape3D.new()
			col.shape = col_shape

			if node_name == "FallenTrees":
				# El cilindro por defecto está de pie (a lo largo de su Y
				# local). Lo tumbamos 90° para que quede horizontal, y lo
				# giramos con el mismo yaw que el tronco visual, para que
				# la colisión apunte en la misma dirección que se ve.
				var lie_down := Basis(Vector3(1, 0, 0), PI / 2.0)
				col.transform = Transform3D(
					Basis(Vector3.UP, placement_yaw) * lie_down,
					Vector3(x, y + col_shape.radius, z)
				)
			else:
				col.position = Vector3(x, y + col_shape.height * 0.5, z)

			collision_body.add_child(col)

		placed += 1

	mm.instance_count = placed

	var mi := MultiMeshInstance3D.new()
	mi.name = "_Generated" + node_name
	mi.multimesh = mm
	if node_name == "DeadGrass":
		var grass_mat := StandardMaterial3D.new()
		grass_mat.albedo_color = grass_color
		grass_mat.roughness = grass_roughness
		grass_mat.metallic = 0.0
		grass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		grass_mat.vertex_color_use_as_albedo = false
		mi.material_override = grass_mat
	add_child(mi)
	_set_owner(mi)

	if wants_collision:
		if collision_body.get_child_count() > 0:
			add_child(collision_body)
			_set_owner(collision_body)
			for col in collision_body.get_children():
				_set_owner(col)
		else:
			collision_body.free()

func _estimate_slope(x: float, z: float) -> float:
	var e := 0.65
	var h0 := _terrain_height(x, z)
	var hx := _terrain_height(x + e, z)
	var hz := _terrain_height(x, z + e)
	return max(abs(hx - h0), abs(hz - h0)) / e

func _set_owner(node: Node) -> void:
	if Engine.is_editor_hint():
		node.owner = get_tree().edited_scene_root
	else:
		node.owner = self
