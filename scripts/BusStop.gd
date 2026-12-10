extends Node3D
@export var wheel_speed_multiplier: float = 0.75  # bajalo más si aún gira rápido
var elapsed: float = 0.0
var bus: Node3D
var player: CharacterBody3D
var message_label: Label
var interact_prompt: Control  # pista "E · interactuar", solo visible muy cerca del banco
var bus_departed: bool = false
var tree_scenes: Array[PackedScene] = []
var bus_wheels: Array[Node3D] = []
var bus_wheel_radii: Array[float] = []
var forest_ambient: AudioStreamPlayer

# =========================
# SISTEMA DEL RECUERDO (banco -> árbol -> botas)
# =========================
var arbol_recuerdo: Node3D
var boots_node: Node3D
var bench_interact_area: Area3D
var boots_interact_area: Area3D
var musica_emocional_bg: AudioStreamPlayer      # suena mientras estás sentado: no posicional, se oye siempre
var musica_emocional_player: AudioStreamPlayer3D # suena tras levantarte: posicional, hay que acercarse al árbol
var gritos_player: AudioStreamPlayer            # los gritos solo suenan durante la escena sentado, siempre en "background"

var player_sitting: bool = false
var _sit_offset: Vector3 = Vector3.ZERO  # desplazamiento que se aplica al sentarse (se deshace al levantarse)
var _player_near_bench: bool = false
var _player_near_boots: bool = false
var fog_encountered: bool = false          # true tras el primer loop de niebla
var recuerdo_secuencia_activa: bool = false
var recuerdo_secuencia_completa: bool = false  # true cuando terminan los gritos
var recuerdo_resuelto: bool = false            # true al interactuar con las botas
var _secuencia_cancelada: bool = false

# El árbol se coloca antes de la pared de niebla (FOG_LOOP_Z = -58), no
# después, para que se pueda llegar caminando sin entrar en el loop.
# Al otro lado del sendero respecto a la marquesina (marquesina en x
# positivo -> árbol en x negativo).
const ARBOL_RECUERDO_Z: float = -46.0
const ARBOL_RECUERDO_X_OFFSET: float = -7.0

var fade_rect: ColorRect
var looping_fog: bool = false
const FOG_LOOP_Z: float = -58.0
const FOG_RESPAWN_Z: float = -1.0

# --- Paso a la escena 2 ---
# Una vez resuelto el recuerdo (botas encontradas), cruzar la misma pared
# de niebla ya no te devuelve al principio: te lleva a la siguiente escena.
# IMPORTANTE: ajusta esta ruta al archivo .tscn real de tu escena 2 en
# cuanto lo crees.
const SIGUIENTE_ESCENA_PATH: String = "res://scenes/BosqueMuerto.tscn"
var _transicionando_escena: bool = false
var _advertido_escena_faltante: bool = false
 
var wood_material: StandardMaterial3D
var foliage_materials: Array[StandardMaterial3D] = []
var _tree_positions: Array[Vector3] = []
var _wind_trees: Array[Node3D] = []
var _wind_phases: Array[float] = []
var _wind_strengths: Array[float] = []
var grass_scenes: Array[PackedScene] = []
var grass_template_meshes: Array[ArrayMesh] = []
var grass_target_heights: Array[float] = [
	0.55,  # 0 - grass base
	0.66,  # 1 - pincushion flower
	0.78   # 2 - snail vine
]
# 0 grass.glb                  -> hierba rasante
# 1 orange_pincushion_flower   -> mata con flor
# 2 snail_vine                 -> mata rastrera / destacada
 
var _path_points: Array[Vector2] = [
	Vector2(-0.45, 0.0),
	Vector2(-2.0, 0.4),
	Vector2(-8.0, -1.2),
	Vector2(-16.0, 1.8),
	Vector2(-24.0, -1.5),
	Vector2(-32.0, 2.2),
	Vector2(-40.0, -1.8),
	Vector2(-48.0, 1.5),
	Vector2(-56.0, -2.0),
	Vector2(-64.0, 1.0),
	Vector2(-72.0, -1.3),
	Vector2(-80.0, 0.5),
	Vector2(-88.0, 0.0),
]
 
func _path_x_at_z(z: float) -> float:
	if z >= _path_points[0].x:
		return _path_points[0].y
	for i in range(_path_points.size() - 1):
		var a: Vector2 = _path_points[i]
		var b: Vector2 = _path_points[i + 1]
		if z <= a.x and z >= b.x:
			var t: float = (a.x - z) / (a.x - b.x)
			return lerp(a.y, b.y, t)
	return _path_points[_path_points.size() - 1].y
 
func _path_dist_at_z(z: float) -> float:
	# Interpola la distancia acumulada a lo largo del camino para un z dado,
	# usando la tabla construida en _build_path(). Necesaria para muestrear
	# el mismo ruido que define el ancho visual del camino.
	if _path_dist_z_points.is_empty():
		return 0.0
	if z >= _path_dist_z_points[0]:
		return _path_dist_values[0]
	var last_idx: int = _path_dist_z_points.size() - 1
	if z <= _path_dist_z_points[last_idx]:
		return _path_dist_values[last_idx]
	for i in range(_path_dist_z_points.size() - 1):
		var za: float = _path_dist_z_points[i]
		var zb: float = _path_dist_z_points[i + 1]
		if z <= za and z >= zb:
			var t: float = (za - z) / max(za - zb, 0.0001)
			return lerp(_path_dist_values[i], _path_dist_values[i + 1], t)
	return _path_dist_values[last_idx]

func _path_half_width_at(z: float) -> float:
	# Ancho real (con ruido) del camino en ese punto, igual que en _build_path().
	# Si el camino todavía no se ha construido, caemos al valor fijo antiguo
	# para no romper nada si se llama demasiado pronto.
	if _path_width_noise == null:
		return PATH_GRASS_CLEAR_HALF_WIDTH
	var dist: float = _path_dist_at_z(z)
	var n: float = _path_width_noise.get_noise_1d(dist / 0.6)
	return max(_PATH_BASE_WIDTH * (1.0 + n * _PATH_WIDTH_NOISE_AMOUNT), _PATH_MIN_WIDTH) * 0.5

func _ready() -> void:
	_make_shared_materials()
	_load_tree_scenes()
	for i in range(tree_scenes.size()):
		var inst := tree_scenes[i].instantiate()
		var total_tris := 0
		total_tris = _count_triangles(inst, total_tris)   # ✅ ahora sí se guarda
		print("Árbol %d: %d triángulos" % [i, total_tris])
		inst.queue_free()
	_build_tree_templates()
	await _build_tree_billboards()
	_load_grass_scenes()
	for i in range(grass_scenes.size()):
		if grass_scenes[i] == null:
			continue
		var inst := grass_scenes[i].instantiate()
		var total_tris := 0
		total_tris = _count_triangles(inst, total_tris)
		print("Grass %d (%s): %d triángulos" % [i, grass_scenes[i].resource_path.get_file(), total_tris])
		inst.queue_free()
	_build_grass_templates()
	_build_environment()
	_build_ambient_audio()
	_build_path()
	_build_road()
	_build_bus()
	_build_forest()
	_build_bus_shelter()
	_build_arbol_recuerdo()
	_build_shelter_ground_patch()
	_build_ground_detail()
	_build_fence_and_sea()
	_build_fog_banks()
	_build_player()
	_build_hud()
	
	# La escena no muestra textos narrativos en pantalla.
	# La narrativa se transmite únicamente con imagen, sonido e interacción.
 
func _process(delta: float) -> void:
	elapsed += delta

	# =========================
	# VIENTO DE LOS ÁRBOLES
	# =========================
	for i in range(_wind_trees.size()):
		var tree := _wind_trees[i]

		if not is_instance_valid(tree):
			continue

		var phase: float = _wind_phases[i]
		var strength: float = _wind_strengths[i]

		var sway_x: float = sin(elapsed * 0.75 + phase) * 0.035 * strength
		var sway_z: float = cos(elapsed * 0.62 + phase * 1.37) * 0.045 * strength

		sway_x += sin(elapsed * 1.45 + phase * 0.7) * 0.012 * strength
		sway_z += cos(elapsed * 1.25 + phase * 1.2) * 0.012 * strength

		var gust: float = sin(elapsed * 0.22 + phase * 0.4) * 0.5 + 0.5

		sway_x *= lerp(0.65, 1.35, gust)
		sway_z *= lerp(0.65, 1.35, gust)

		tree.rotation.x = sway_x
		tree.rotation.z = sway_z

	# =========================
	# LOOP DEL JUGADOR
	# =========================
	if is_instance_valid(player):
		var limit_x: float = 28.0

		if player.position.x > limit_x:
			player.position.x = -limit_x + 0.5
		elif player.position.x < -limit_x:
			player.position.x = limit_x - 0.5

	# =========================
	# LOOP DE LA NIEBLA / PASO A LA ESCENA 2
	# =========================
	if is_instance_valid(player) and not looping_fog and player.position.z < FOG_LOOP_Z:
		if recuerdo_resuelto:
			if not _transicionando_escena:
				_avanzar_a_siguiente_escena()
		else:
			_trigger_fog_loop()

	# =========================
	# PISTA VISUAL "E · Interactuar" (banco y botas)
	# =========================
	if is_instance_valid(interact_prompt) and is_instance_valid(player):
		var mostrar_prompt: bool = false

		if is_instance_valid(bench_interact_area):
			var puede_sentarse: bool = fog_encountered and not player_sitting and not recuerdo_secuencia_activa and not recuerdo_secuencia_completa and not recuerdo_resuelto
			if puede_sentarse and player.global_position.distance_to(bench_interact_area.global_position) < 1.4:
				mostrar_prompt = true

		if not mostrar_prompt and is_instance_valid(boots_interact_area):
			if _player_near_boots and recuerdo_secuencia_completa and not recuerdo_resuelto and boots_node.visible:
				mostrar_prompt = true

		interact_prompt.visible = mostrar_prompt

	# =========================
	# SISTEMA DEL RECUERDO
	# =========================
	if Input.is_action_just_pressed("interact"):
		_handle_interact()

	# Las botas aparecen gradualmente (fade + escala) a medida que el
	# jugador se acerca, solo una vez que terminó la secuencia de audio.
	if recuerdo_secuencia_completa and not recuerdo_resuelto and is_instance_valid(boots_node) and is_instance_valid(player):
		var dist: float = player.global_position.distance_to(boots_node.global_position)
		var target_scale: float = clamp(inverse_lerp(6.0, 2.0, dist), 0.0, 1.0)
		if target_scale > 0.0 and not boots_node.visible:
			boots_node.visible = true
		boots_node.scale = boots_node.scale.lerp(Vector3.ONE * target_scale, delta * 3.0)

	# =========================
	# AUTOBÚS
	# =========================
	if is_instance_valid(bus) and not bus_departed:

		var bus_speed: float = 3.5

		bus.position.x += bus_speed * delta
		bus.position.y = 0.05 + sin(elapsed * 3.0) * 0.01

		for i in range(bus_wheels.size()):
			var wheel = bus_wheels[i]
			if is_instance_valid(wheel):
				var radius: float = bus_wheel_radii[i] if i < bus_wheel_radii.size() else 0.43
				var wheel_angular_speed: float = (bus_speed / radius) * wheel_speed_multiplier
				wheel.rotate_y(wheel_angular_speed * delta)

		if bus.position.x > 42.0:
			bus.queue_free()
			bus = null
			bus_departed = true
			bus_wheels.clear()
			bus_wheel_radii.clear()

var world_env: WorldEnvironment  # guarda la referencia al construir el entorno

func _load_grass_scenes() -> void:
	# Quitamos por completo el green flowering y el pincushion.
	# El pincushion era la especie más cara en triángulos por
	# instancia; lo quitamos del todo (ni se carga ni se instancia)
	# y su cuota de densidad pasa al grass.glb base, que es el más
	# barato de los tres.
	grass_scenes = [
		load("res://assets/grass/grass.glb"),                    # 0 - grass base
		null,                                                      # 1 - pincushion (desactivado)
		load("res://assets/grass/snail_vine_free_download.glb"), # 2 - rastrera
	]

func _build_grass_templates() -> void:
	grass_template_meshes.clear()
	for i in range(grass_scenes.size()):
		var scene = grass_scenes[i]
		if scene == null:
			grass_template_meshes.append(null)
			continue

		var instance := scene.instantiate()
		var aabb: AABB = _get_combined_aabb(instance)
		var raw_height: float = max(aabb.size.y, 0.001)
		var target_height: float = grass_target_heights[i] if i < grass_target_heights.size() else 0.4
		var normalize_scale: float = target_height / raw_height

		var base_offset: Vector3 = Vector3(
			aabb.position.x + aabb.size.x * 0.5,
			aabb.position.y,
			aabb.position.z + aabb.size.z * 0.5
		) * normalize_scale

		var st_by_material: Dictionary = {}
		_collect_mesh_surfaces(instance, Transform3D.IDENTITY, normalize_scale, base_offset, st_by_material)

		var combined := ArrayMesh.new()
		for material in st_by_material.keys():
			var st: SurfaceTool = st_by_material[material]
			st.index()
			var arr_mesh: ArrayMesh = st.commit()
			for s in range(arr_mesh.get_surface_count()):
				var idx: int = combined.get_surface_count()
				combined.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr_mesh.surface_get_arrays(s))
				if material != null:
					combined.surface_set_material(idx, material)

		grass_template_meshes.append(combined)
		instance.queue_free()
			
const PATH_GRASS_CLEAR_HALF_WIDTH: float = 1.10  # fallback si aún no se ha construido el camino
const PATH_VEGETATION_MARGIN: float = 0.10        # colchón mínimo sobre el ancho REAL del camino
const GROUND_GRASS_CELL_SIZE: float = 0.62

# --------------------------------------------------------
# Ancho real del camino (con ruido) compartido entre
# _build_path() y toda la generación de vegetación/objetos,
# para que el borde "sin hierba" siga exactamente el borde
# visual del camino en vez de un margen fijo desincronizado.
# --------------------------------------------------------
var _path_width_noise: FastNoiseLite
const _PATH_BASE_WIDTH: float = 3.0
const _PATH_WIDTH_NOISE_AMOUNT: float = 0.35
const _PATH_MIN_WIDTH: float = 0.6
var _path_dist_z_points: PackedFloat32Array = []   # z de cada punto baked (orden del path)
var _path_dist_values: PackedFloat32Array = []      # distancia acumulada en ese mismo punto
# El sendero llega aproximadamente a 2.0 m del centro en su zona más ancha.
# Dejamos 0.5 m de tolerancia visual hacia dentro del borde para que
# la vegetación empiece aproximadamente 0.5 m antes del límite visible.


func _scatter_glb_grass(
	species_idx: int,
	count: int,
	tree_gap: float,
	scale_min: float,
	scale_max: float,
	rng: RandomNumberGenerator,
	max_visible_distance: float = 45.0,
	extra_clearance: float = 0.0
) -> void:
	if species_idx >= grass_template_meshes.size():
		return
	var mesh: ArrayMesh = grass_template_meshes[species_idx]
	if mesh == null:
		return

	var aabb: AABB = mesh.get_aabb()
	var footprint_radius: float = max(aabb.size.x, aabb.size.z) * 0.5 * scale_max
	var clearance: float = extra_clearance + footprint_radius

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count

	var placed := 0
	var attempts := 0
	while placed < count and attempts < count * 14:
		attempts += 1
		var x: float = rng.randf_range(-41.0, 41.0)
		var z: float = rng.randf_range(-57.0, -0.25)
		var path_x: float = _path_x_at_z(z)
		var lateral_distance: float = absf(x - path_x)

		if _grass_in_fog_exclusion(x, z):
			continue

		# --------------------------------------------------------
		# OPTIMIZACIÓN: no generamos hierba dentro de las zonas
		# de niebla densa de los laterales ni en la niebla de cierre.
		# El efecto visual queda oculto y ahorramos bastantes
		# instancias / triángulos.
		# --------------------------------------------------------
		# Vegetación casi pegada al borde REAL del sendero (que varía con
		# ruido). Antes usábamos un margen fijo que no coincidía con el
		# ancho visual del camino y dejaba franjas de tierra sin cubrir
		# cuando el camino se estrechaba.
		if lateral_distance < _path_half_width_at(z) + PATH_VEGETATION_MARGIN:
			continue

		if _is_reserved_ground(x, z, 0.08 + clearance):
			continue
		if _too_close_to_tree(x, z, tree_gap):
			continue

		var t := Transform3D()
		t = t.rotated(Vector3.UP, rng.randf_range(0.0, TAU))

		# Variación pequeña para que las matas no parezcan clones,
		# pero evitando escalar demasiado los modelos originales.
		var s: float = rng.randf_range(scale_min, scale_max)
		var vertical_scale: float = rng.randf_range(0.92, 1.10)
		t.basis = t.basis.scaled(Vector3(s, s * vertical_scale, s))
		t.origin = Vector3(x, 0.0, z)
		mm.set_instance_transform(placed, t)
		placed += 1

	if placed < count:
		mm.instance_count = placed

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = max_visible_distance
	mmi.visibility_range_end_margin = 10.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)

func _trigger_fog_loop() -> void:
	looping_fog = true
	fog_encountered = true  # a partir de ahora el banco puede interactuarse

	if is_instance_valid(player):
		player.velocity = Vector3.ZERO

	# El color de transición representa la niebla:
	# no es negro, sino una luz blanca/gris muy difusa.
	fade_rect.color = Color(0.92, 0.94, 0.93, 0.0)

	var tw := create_tween()

	# Entramos progresivamente en la niebla.
	tw.tween_property(
		fade_rect,
		"color:a",
		1.0,
		0.75
	).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

	# Cuando ya no vemos nada, hacemos el teletransporte.
	tw.tween_callback(_respawn_on_path)

	# Pequeña pausa para dar sensación de que seguimos
	# dentro de la niebla.
	tw.tween_interval(0.25)

	# Salimos poco a poco de la niebla.
	tw.tween_property(
		fade_rect,
		"color:a",
		0.0,
		1.25
	).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	tw.tween_callback(func() -> void:
		looping_fog = false
	)
 
func _respawn_on_path() -> void:
	if not is_instance_valid(player):
		return
	player.position.z = FOG_RESPAWN_Z
	player.position.x = _path_x_at_z(FOG_RESPAWN_Z)
	player.velocity = Vector3.ZERO

func _avanzar_a_siguiente_escena() -> void:
	# Se llama cuando el jugador cruza la pared de niebla YA con el
	# recuerdo resuelto: en vez de reaparecer en el mismo camino, esta vez
	# la niebla te lleva a la escena 2.
	if not ResourceLoader.exists(SIGUIENTE_ESCENA_PATH):
		if not _advertido_escena_faltante:
			_advertido_escena_faltante = true
			push_warning("No existe la escena en '%s'. Crea ese archivo (o cambia SIGUIENTE_ESCENA_PATH) para que el paso de niebla funcione." % SIGUIENTE_ESCENA_PATH)
		return

	_transicionando_escena = true

	if is_instance_valid(player):
		player.velocity = Vector3.ZERO
		player.movement_enabled = false

	fade_rect.color = Color(0.92, 0.94, 0.93, 0.0)
	var tw := create_tween()
	tw.tween_property(
		fade_rect,
		"color:a",
		1.0,
		0.9
	).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

	# Un pelín más larga que la pausa del loop normal: da tiempo a que la
	# música/ambiente de esta escena se apague antes de cargar la otra.
	tw.tween_interval(0.4)

	tw.tween_callback(func() -> void:
		get_tree().change_scene_to_file(SIGUIENTE_ESCENA_PATH)
	)

# =========================================================
# SISTEMA DEL RECUERDO: árbol fijo + secuencia de audio + botas
# =========================================================

func _build_arbol_recuerdo() -> void:
	var z: float = ARBOL_RECUERDO_Z
	var x: float = _path_x_at_z(z) + ARBOL_RECUERDO_X_OFFSET

	# Semilla fija: este árbol siempre tiene el mismo aspecto entre
	# partidas, no es parte del bosque generado aleatoriamente.
	var rng := RandomNumberGenerator.new()
	rng.seed = 77777
	arbol_recuerdo = _add_glb_tree(Vector3(x, 0.0, z), 1.05, 900001, rng, true, 0.0)
	arbol_recuerdo.name = "ArbolRecuerdo"

	# Música emocional en "background": mientras estás sentado se oye por
	# igual sin importar la distancia, para que la escena tenga peso.
	musica_emocional_bg = AudioStreamPlayer.new()
	musica_emocional_bg.bus = "Master"
	musica_emocional_bg.autoplay = false
	add_child(musica_emocional_bg)

	# Misma música, pero posicional: se activa cuando terminan los gritos
	# y el jugador se levanta, para que a partir de ahí haya que acercarse
	# al árbol para seguir oyéndola.
	musica_emocional_player = AudioStreamPlayer3D.new()
	musica_emocional_player.max_distance = 90.0
	musica_emocional_player.unit_size = 6.0    # antes 10: sigue sonando demasiado alto al levantarte, atenúa más rápido con la distancia
	musica_emocional_player.volume_db = -6.0   # antes 0: bajamos también el volumen base, no solo la atenuación
	musica_emocional_player.autoplay = false
	arbol_recuerdo.add_child(musica_emocional_player)

	# Los gritos incrementales también en "background": solo suenan
	# mientras el jugador está sentado en la escena, nunca hace falta que
	# sean posicionales.
	gritos_player = AudioStreamPlayer.new()
	gritos_player.bus = "Master"
	gritos_player.autoplay = false
	add_child(gritos_player)
	gritos_player.finished.connect(_on_gritos_terminados)

	# --- Botas colgadas de un clavo real en el tronco.
	# El clavo y las botas son hijos del árbol para que acompañen su movimiento.
	var boots_scene: PackedScene = load("res://assets/props/hiking_boots.glb")
	boots_node = boots_scene.instantiate()

	var trunk_radius: float = 0.55
	var hang_height: float = 1.5
	var attach_dir: Vector3 = Vector3(-0.6, 0.0, -0.4).normalized()
	var tree_attach_world := Vector3(x, 0.0, z) + attach_dir * trunk_radius + Vector3(0.0, hang_height, 0.0)

	# Clavo: pequeño cilindro metálico que sobresale de la corteza.
	var nail := MeshInstance3D.new()
	nail.name = "BootsNail"
	var nail_mesh := CylinderMesh.new()
	nail_mesh.top_radius = 0.035
	nail_mesh.bottom_radius = 0.035
	nail_mesh.height = 0.18
	nail.mesh = nail_mesh
	var nail_mat := StandardMaterial3D.new()
	nail_mat.albedo_color = Color("#202020")
	nail_mat.metallic = 0.65
	nail_mat.roughness = 0.35
	nail.material_override = nail_mat
	arbol_recuerdo.add_child(nail)
	nail.global_position = tree_attach_world - attach_dir * 0.04
	nail.quaternion = Quaternion(Vector3.UP, attach_dir)

	# Las botas quedan justo debajo y un poco por delante del clavo,
	# inclinadas como si estuvieran enganchadas por las trabillas.
	arbol_recuerdo.add_child(boots_node)
	boots_node.global_position = tree_attach_world + attach_dir * 0.10 + Vector3(0.0, -0.16, 0.0)
	boots_node.global_rotation = Vector3(0.0, atan2(attach_dir.x, attach_dir.z), deg_to_rad(12.0))
	boots_node.visible = false
	boots_node.scale = Vector3.ZERO

	boots_interact_area = Area3D.new()
	boots_interact_area.name = "BootsInteractArea"
	arbol_recuerdo.add_child(boots_interact_area)
	boots_interact_area.global_position = boots_node.global_position
	var boots_shape := CollisionShape3D.new()
	var boots_sphere := SphereShape3D.new()
	boots_sphere.radius = 1.6
	boots_shape.shape = boots_sphere
	boots_interact_area.add_child(boots_shape)
	boots_interact_area.body_entered.connect(func(b: Node3D) -> void:
		if b == player:
			_player_near_boots = true
	)
	boots_interact_area.body_exited.connect(func(b: Node3D) -> void:
		if b == player:
			_player_near_boots = false
	)
 
func _handle_interact() -> void:
	if player_sitting and recuerdo_secuencia_activa and not recuerdo_secuencia_completa:
		_levantarse_antes_de_tiempo()
	elif _player_near_bench and not player_sitting and fog_encountered and not recuerdo_secuencia_activa and not recuerdo_secuencia_completa and not recuerdo_resuelto:
		_sentarse_en_banco()
	elif _player_near_boots and recuerdo_secuencia_completa and not recuerdo_resuelto:
		_resolver_recuerdo()

func _sentarse_en_banco() -> void:
	player_sitting = true
	player.movement_enabled = false  # la cámara sigue libre, solo se bloquea caminar
	player.velocity = Vector3.ZERO
	await _animar_sentarse()
	_iniciar_secuencia_recuerdo()

func _animar_sentarse() -> void:
	# Giro de 180° de cámara al sentarse (para quedar mirando hacia el
	# frente del banco) + un pequeño salto (sube y baja poco, no se deja
	# caer del todo) + avance hacia delante para quedar sentado ENCIMA del
	# banco, no delante ni detrás de él.
	if not is_instance_valid(player) or not is_instance_valid(player.camera):
		return

	var base_y: float = player.camera_base_pos.y
	var forward_offset: Vector3 = -player.transform.basis.z * 0.35  # avanza hacia el banco
	_sit_offset = forward_offset
	var target_pos: Vector3 = player.position + forward_offset

	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(player, "position", target_pos, 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(player, "rotation:y", player.rotation.y + PI, 0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(player.camera, "position:y", base_y + 0.10, 0.12).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await tw.finished

	# El límite de cámara sentado se fija AQUÍ, ya con el giro de 180°
	# terminado, para que el centro permitido sea el de cara al banco y no
	# el de antes de girar (si no, al mover el ratón el límite quedaba al
	# revés y volvía a mirar hacia fuera).
	player.set_sitting(true)

	var tw2 := create_tween()
	tw2.tween_property(player.camera, "position:y", base_y - 0.22, 0.18).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	await tw2.finished

func _animar_levantarse() -> void:
	# Sin giro de 180° al levantarse: solo un pequeño salto de la cámara y
	# se deshace el desplazamiento hacia atrás aplicado al sentarse.
	if not is_instance_valid(player) or not is_instance_valid(player.camera):
		return
	var base_y: float = player.camera_base_pos.y

	if _sit_offset != Vector3.ZERO:
		var undo_pos: Vector3 = player.position - _sit_offset
		_sit_offset = Vector3.ZERO
		var tw_pos := create_tween()
		tw_pos.tween_property(player, "position", undo_pos, 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	var tw := create_tween()
	tw.tween_property(player.camera, "position:y", base_y + 0.10, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(player.camera, "position:y", base_y, 0.18).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	await tw.finished

	player.set_sitting(false)

func _iniciar_secuencia_recuerdo() -> void:
	recuerdo_secuencia_activa = true
	_secuencia_cancelada = false

	# Paso 1: el ambiente se apaga lentamente, no de golpe.
	if forest_ambient and forest_ambient.playing:
		var tw_cut := create_tween()
		tw_cut.tween_property(forest_ambient, "volume_db", -40.0, 3.5)
		tw_cut.tween_callback(func(): forest_ambient.stop())

	# Paso 2: mantenemos un silencio largo para separar claramente
	# el entorno del recuerdo.
	# A los 10 segundos de sentarse entra la música melancólica.
	await get_tree().create_timer(10.0).timeout
	if _secuencia_cancelada:
		return

	# Paso 3: música emocional en background, entrando de forma suave.
	var loop_stream: AudioStream = load("res://assets/audio/loop.ogg")
	if loop_stream is AudioStreamOggVorbis:
		loop_stream.loop = true
	musica_emocional_bg.stream = loop_stream
	musica_emocional_bg.volume_db = -40.0
	musica_emocional_bg.play()

	var tw_music := create_tween()
	tw_music.tween_property(musica_emocional_bg, "volume_db", -8.0, 2.5)

	# Paso 4: el audio empieza exactamente cuando entra la música melancólica,
	# a los 10 segundos. Ambos comienzan juntos; la música sigue entrando
	# gradualmente por su fade-in.
	gritos_player.stream = load("res://assets/audio/promesas.ogg")
	gritos_player.play()

func _pasar_musica_a_local() -> void:
	# En el momento en que terminan los gritos y el jugador se levanta, la
	# música deja de sonar en "background" (audible en todo el mapa) y
	# pasa a sonar de forma posicional desde el árbol: a partir de aquí
	# hay que acercarse para seguir oyéndola, como pista de que "el
	# sonido viene de algún lugar".
	if not is_instance_valid(musica_emocional_bg) or not is_instance_valid(musica_emocional_player):
		return
	var pos: float = musica_emocional_bg.get_playback_position()
	musica_emocional_player.stream = musica_emocional_bg.stream
	musica_emocional_player.play(pos)

	var tw := create_tween()
	tw.tween_property(musica_emocional_bg, "volume_db", -40.0, 1.2)
	tw.tween_callback(func(): musica_emocional_bg.stop())

func _levantarse_antes_de_tiempo() -> void:
	# El jugador cortó la secuencia con "E" antes de que terminaran los
	# gritos. La música NO sigue sonando -- se corta todo y se restaura
	# el ambiente general, como si no hubiera pasado nada. El jugador
	# puede volver a sentarse cuando quiera para intentarlo de nuevo.
	_secuencia_cancelada = true
	recuerdo_secuencia_activa = false

	musica_emocional_bg.stop()
	gritos_player.stop()

	if forest_ambient:
		forest_ambient.volume_db = -8.0
		if not forest_ambient.playing:
			forest_ambient.play()

	await _animar_levantarse()
	player_sitting = false
	player.movement_enabled = true

func _on_gritos_terminados() -> void:
	# Paso 5: el clip de gritos termina solo en su punto más álgido
	# (así está editado el archivo de audio, no se corta por código).
	# Paso 6: la música en loop se mantiene sonando desde el árbol hasta
	# que el jugador interactúa con las botas.
	if _secuencia_cancelada:
		return  # se canceló justo en el filo, no seguimos

	recuerdo_secuencia_activa = false
	recuerdo_secuencia_completa = true

	_pasar_musica_a_local()

	await _animar_levantarse()
	player_sitting = false
	player.movement_enabled = true


func _resolver_recuerdo() -> void:
	if recuerdo_resuelto:
		return
	recuerdo_resuelto = true

	if is_instance_valid(boots_node):
		boots_node.visible = true
		boots_node.scale = Vector3.ONE

	var tw_music := create_tween()
	tw_music.tween_property(musica_emocional_player, "volume_db", -40.0, 1.6)
	tw_music.tween_callback(func(): musica_emocional_player.stop())

	_disipar_niebla_de_fondo()


func _disipar_niebla_de_fondo() -> void:
	# En vez de rastrear cada FogVolume individualmente, recorremos los
	# hijos directos de la escena y bajamos la densidad de todos los que
	# encontremos (incluye la pared de cierre y las bandas laterales).
	for child in get_children():
		if child is FogVolume:
			var mat: FogMaterial = child.material
			if mat:
				var tw_fog := create_tween()
				tw_fog.tween_property(mat, "density", mat.density * 0.15, 3.0)

 
func _make_shared_materials() -> void:
	wood_material = _make_material(Color("#4b382c"), 0.97)
	foliage_materials.clear()
	foliage_materials.append(_make_foliage_material(Color("#304635")))
	foliage_materials.append(_make_foliage_material(Color("#3f5640")))
	foliage_materials.append(_make_foliage_material(Color("#4f6548")))
func _load_tree_scenes() -> void:
	tree_scenes = [
		load("res://assets/trees/high_quality_tree_46.glb"),
		load("res://assets/trees/realistic_tree.glb"),
		load("res://assets/trees/tree_test.glb"),
	]

	_bg_tree_transforms.clear()
	_mid_tree_transforms.clear()

	for i in range(tree_scenes.size()):
		_bg_tree_transforms.append([])
		_mid_tree_transforms.append([])
		
func _add_glb_tree(pos: Vector3, scale_factor: float, seed_value: int, rng: RandomNumberGenerator, cast_shadows: bool = true, max_visible_distance: float = 0.0) -> Node3D:
	_tree_positions.append(pos)

	if tree_scenes.is_empty():
		return null

	var idx: int = rng.randi_range(0, tree_scenes.size() - 1)
	var scene: PackedScene = tree_scenes[idx]
	var instance := scene.instantiate()
	instance.name = "Tree_%03d" % seed_value

	var wrapper := Node3D.new()
	wrapper.name = "TreeWrapper_%03d" % seed_value
	add_child(wrapper)
	wrapper.add_child(instance)

	var aabb: AABB = _get_combined_aabb(instance)
	if aabb.size.length() > 0.0:
		var target_height: float = 11.5 * scale_factor
		var raw_height: float = max(aabb.size.y, 0.001)
		var normalize_scale: float = target_height / raw_height
		instance.scale = Vector3.ONE * normalize_scale
		var base_center: Vector3 = Vector3(
			aabb.position.x + aabb.size.x * 0.5,
			aabb.position.y,
			aabb.position.z + aabb.size.z * 0.5
		) * normalize_scale
		instance.position = -base_center
	else:
		instance.scale = Vector3.ONE * scale_factor

	# --- NUEVO: aplicar LOD por distancia y sombra selectiva ---
	_configure_tree_rendering(instance, cast_shadows, max_visible_distance)

	var bury_depth: float = rng.randf_range(0.32, 0.55) * scale_factor
	wrapper.position = pos + Vector3(0.0, -bury_depth, 0.0)
	wrapper.rotation.y = rng.randf_range(-PI, PI)
	_wind_trees.append(wrapper)
	_wind_phases.append(rng.randf_range(0.0, TAU))
	_wind_strengths.append(rng.randf_range(0.7, 1.3))

	var body := StaticBody3D.new()
	body.position = pos + Vector3(0.0, -bury_depth, 0.0)
	body.rotation.y = wrapper.rotation.y
	add_child(body)
	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.5 * scale_factor
	shape.height = 6.0 * scale_factor
	col.shape = shape
	col.position.y = shape.height * 0.5
	body.add_child(col)

	return wrapper


func _configure_tree_rendering(node: Node, cast_shadows: bool, max_visible_distance: float) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		if not cast_shadows:
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if max_visible_distance > 0.0:
			gi.visibility_range_end = max_visible_distance
			gi.visibility_range_end_margin = 6.0  # fade suave, evita "pop"
			gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF

	for child in node.get_children():
		_configure_tree_rendering(child, cast_shadows, max_visible_distance)

func _get_combined_aabb(node: Node3D, parent_transform: Transform3D = Transform3D.IDENTITY) -> AABB:
	# Recorre el modelo importado y calcula el AABB combinado de todas sus
	# mallas, acumulando las transformaciones locales de cada nodo hijo.
	# Esto nos da el tamaño y posición reales del modelo sin asumir nada
	# sobre cómo vino exportado el archivo .glb.
	var accumulated: Transform3D = parent_transform * node.transform
	var result := AABB()
	var first := true

	if node is VisualInstance3D:
		var local_aabb: AABB = (node as VisualInstance3D).get_aabb()
		result = accumulated * local_aabb
		first = false

	for child in node.get_children():
		if child is Node3D:
			var child_aabb: AABB = _get_combined_aabb(child, accumulated)
			if child_aabb.size.length() > 0.0:
				if first:
					result = child_aabb
					first = false
				else:
					result = result.merge(child_aabb)

	return result
func _build_environment() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()

	var sky := Sky.new()
	var sky_shader := Shader.new()
	sky_shader.code = _get_cloudy_sky_shader_code()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = sky_shader
	sky_mat.set_shader_parameter("sky_top_color", Color("#4d514e"))
	sky_mat.set_shader_parameter("sky_horizon_color", Color("#6d716e"))
	sky_mat.set_shader_parameter("cloud_color", Color("#8a8c86"))
	sky_mat.set_shader_parameter("cloud_coverage", 0.68)
	sky_mat.set_shader_parameter("cloud_speed", 0.006)
	sky.sky_material = sky_mat

	env.environment.sky = sky
	env.environment.background_mode = Environment.BG_SKY
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color("#7c807d")
	env.environment.ambient_light_energy = 0.42

	# Niebla general de fondo, más oscura y densa
	env.environment.fog_enabled = true
	env.environment.fog_light_color = Color("#7c807d")
	env.environment.fog_light_energy = 0.55
	env.environment.fog_sun_scatter = 0.0
	env.environment.fog_enabled = true
	env.environment.fog_density = 0.012
	env.environment.fog_depth_curve = 1.8
	env.environment.fog_aerial_perspective = 0.20

	env.environment.volumetric_fog_enabled = true
	env.environment.volumetric_fog_density = 0.008
	env.environment.volumetric_fog_albedo = Color("#7c807d")
	env.environment.volumetric_fog_anisotropy = 0.2
	env.environment.volumetric_fog_length = 120.0

	env.environment.ssao_enabled = true
	env.environment.ssao_radius = 1.5
	env.environment.ssao_intensity = 2.0
	env.environment.ssao_power = 1.2
	env.environment.glow_enabled = true
	env.environment.glow_intensity = 0.55
	env.environment.glow_strength = 0.75
	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.environment.tonemap_exposure = 0.82
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28, -35, 0)
	sun.light_color = Color("#e8e4dc")
	sun.light_energy = 0.62
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 28.0
	add_child(sun)

	var ground_body := _add_static_box(Vector3(90, 0.35, 100), Vector3(0, -0.28, -25), Color("#4c5547"))
	_apply_procedural_grass_ground(ground_body)


func _apply_procedural_grass_ground(body: StaticBody3D) -> void:
	# El suelo era una caja de color plano: cualquier hueco entre la hierba
	# instanciada se veía como tierra lisa, sin variación, por muy densa
	# que fuera la hierba alrededor. Este shader procedural (basado en
	# posición del mundo, no en UV, para que no se estire con el tamaño
	# de la caja) simula "césped rasante" con manchas de verde variable,
	# de forma que cualquier hueco entre matas se lea como hierba corta
	# y no como agujero de tierra pelada.
	for child in body.get_children():
		if child is MeshInstance3D:
			var shader := Shader.new()
			shader.code = _get_ground_grass_shader_code()
			var mat := ShaderMaterial.new()
			mat.shader = shader
			mat.set_shader_parameter("color_a", Color("#3a4a34"))
			mat.set_shader_parameter("color_b", Color("#4d5f42"))
			mat.set_shader_parameter("color_dark", Color("#232f20"))
			mat.set_shader_parameter("noise_scale", 1.8)
			mat.set_shader_parameter("detail_scale", 11.0)
			(child as MeshInstance3D).material_override = mat


func _get_ground_grass_shader_code() -> String:
	return """
shader_type spatial;
render_mode diffuse_lambert, cull_back;

uniform vec4 color_a : source_color = vec4(0.22, 0.30, 0.20, 1.0);
uniform vec4 color_b : source_color = vec4(0.30, 0.38, 0.26, 1.0);
uniform vec4 color_dark : source_color = vec4(0.14, 0.19, 0.13, 1.0);
uniform float noise_scale = 1.8;
uniform float detail_scale = 11.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 2; i++) {
		v += amp * value_noise(p);
		p *= 2.02;
		amp *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 p = world_pos.xz;
	float base = fbm(p * noise_scale);
	float detail = value_noise(p * detail_scale);

	vec3 col = mix(color_a.rgb, color_b.rgb, base);
	col = mix(col, color_dark.rgb, smoothstep(0.55, 0.85, detail) * 0.35);

	ALBEDO = col;
	ROUGHNESS = 0.95;
	METALLIC = 0.0;
}
"""


func _get_cloudy_sky_shader_code() -> String:
	return """
shader_type sky;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);

	f = f * f * (3.0 - 2.0 * f);

	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));

	return mix(
		mix(a, b, f.x),
		mix(c, d, f.x),
		f.y
	);
}

float fbm(vec2 p) {
	float value = 0.0;
	float amplitude = 0.5;

	for (int i = 0; i < 4; i++) {
		value += noise(p) * amplitude;
		p = p * 2.0 + vec2(17.1, 9.2);
		amplitude *= 0.5;
	}

	return value;
}

void sky() {
	vec3 dir = normalize(EYEDIR);

	// Altura del cielo.
	float h = clamp(dir.y * 0.5 + 0.5, 0.0, 1.0);

	vec3 horizon = vec3(0.33, 0.35, 0.34);
	vec3 zenith = vec3(0.18, 0.20, 0.20);

	vec3 sky_col = mix(horizon, zenith, smoothstep(0.05, 0.85, h));

	// Coordenadas horizontales para las nubes.
	vec2 cloud_uv = dir.xz / max(abs(dir.y), 0.18);

	cloud_uv *= 0.32;
	cloud_uv += vec2(TIME * 0.004, TIME * 0.0015);

	float cloud = fbm(cloud_uv);

	// Más nube cerca del horizonte.
	float cloud_mask = smoothstep(0.18, 0.82, cloud);
	cloud_mask *= smoothstep(0.02, 0.65, h);

	vec3 cloud_col = vec3(0.46, 0.48, 0.46);

	COLOR = mix(sky_col, cloud_col, cloud_mask * 0.58);
}
"""

func _build_path() -> void:
	# El suelo (_add_static_box) mide 0.35 de alto y está en y=-0.28,
	# así que su cara superior real está en y = -0.28 + 0.35/2 = -0.105.
	# Colocamos el sendero justo por encima de esa cara para que no quede
	# flotando ni se solape (evita el "z-fighting").
	var ground_top_y: float = -0.05
	var curve := Curve3D.new()
	for p in _path_points:
		curve.add_point(Vector3(p.y, ground_top_y, p.x))
	curve.bake_interval = 0.5
 
	var pts: PackedVector3Array = curve.get_baked_points()
	if pts.size() < 2: return
 
	_path_width_noise = FastNoiseLite.new()
	_path_width_noise.seed = 777
	_path_width_noise.frequency = 1.0
	_path_width_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	var noise := _path_width_noise

	var color_noise := FastNoiseLite.new()
	color_noise.seed = 555
	color_noise.frequency = 0.18
 
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var width: float = _PATH_BASE_WIDTH
	var dist: float = 0.0

	# Guardamos el primer punto para que _path_dist_at_z() pueda
	# interpolar también antes del primer segmento.
	_path_dist_z_points.clear()
	_path_dist_values.clear()
	_path_dist_z_points.append(pts[0].z)
	_path_dist_values.append(0.0)

	for i in range(pts.size() - 1):
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]

		var forward: Vector3 = (p1 - p0).normalized()

		var right := forward.cross(Vector3.UP)
		if right.length() < 0.001:
			right = Vector3.RIGHT
		else:
			right = right.normalized()

		var n0: float = noise.get_noise_1d(dist / 0.6)
		var dist_next: float = dist + p0.distance_to(p1)
		var n1: float = noise.get_noise_1d(dist_next / 0.6)

		var half_w0: float = max(width * (1.0 + n0 * _PATH_WIDTH_NOISE_AMOUNT), _PATH_MIN_WIDTH) * 0.5
		var half_w1: float = max(width * (1.0 + n1 * _PATH_WIDTH_NOISE_AMOUNT), _PATH_MIN_WIDTH) * 0.5

		_path_dist_z_points.append(p1.z)
		_path_dist_values.append(dist_next)

		var left0 := p0 - right * half_w0
		var right0 := p0 + right * half_w0
		var left1 := p1 - right * half_w1
		var right1 := p1 + right * half_w1

		var v0: float = dist / width
		var v1: float = dist_next / width

		var path_color := Color("#6f5b48")

	# Triángulo 1
		st.set_normal(Vector3.UP)
		st.set_color(path_color)
		st.set_uv(Vector2(0.0, v0))
		st.add_vertex(left0)

		st.set_normal(Vector3.UP)
		st.set_color(path_color)
		st.set_uv(Vector2(1.0, v0))
		st.add_vertex(right0)

		st.set_normal(Vector3.UP)
		st.set_color(path_color)
		st.set_uv(Vector2(0.0, v1))
		st.add_vertex(left1)

	# Triángulo 2
		st.set_normal(Vector3.UP)
		st.set_color(path_color)
		st.set_uv(Vector2(1.0, v0))
		st.add_vertex(right0)

		st.set_normal(Vector3.UP)
		st.set_color(path_color)
		st.set_uv(Vector2(1.0, v1))
		st.add_vertex(right1)

		st.set_normal(Vector3.UP)
		st.set_color(path_color)
		st.set_uv(Vector2(0.0, v1))
		st.add_vertex(left1)

		dist = dist_next
	
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "PathMesh"
	mesh_instance.mesh = st.commit()
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#6f5b48")
	mat.vertex_color_use_as_albedo = false
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = 2
	mesh_instance.material_override = mat
	add_child(mesh_instance)
 
func _build_road() -> void:
	var road := _add_static_box(Vector3(60.0, 0.35, 5.6), Vector3(0.0, -0.18, 2.8), Color("#14171a"))
	road.name = "BusRoad"
	_add_box_to(self, Vector3(60.0, 0.35, 0.16), Vector3(0.0, -0.10, 0.02), Color("#54574f"))
	_add_box_to(self, Vector3(60.0, 0.35, 0.16), Vector3(0.0, -0.10, 5.58), Color("#54574f"))
	for x in range(-28, 29, 4):
		_add_box_to(self, Vector3(1.8, 0.2, 0.08), Vector3(float(x), -0.08, 2.8), Color("#d6bc59"))
 
func _build_fence_and_sea() -> void:
	var sea := MeshInstance3D.new()
	var sea_mesh := BoxMesh.new()
	sea_mesh.size = Vector3(120.0, 0.5, 60.0)
	sea.mesh = sea_mesh
	sea.position = Vector3(0.0, -0.3, 36.5)
	var sea_mat := StandardMaterial3D.new()
	sea_mat.albedo_color = Color("#292626")
	sea_mat.roughness = 0.1
	sea_mat.metallic = 0.8
	sea.material_override = sea_mat
	add_child(sea)
 
	var fence := StaticBody3D.new()
	fence.name = "BoundaryFence"
	fence.position = Vector3(0.0, 0.0, 5.8)
	add_child(fence)
 
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(100.0, 3.0, 0.5)
	col.shape = shape
	col.position = Vector3(0.0, 1.5, 0.0)
	fence.add_child(col)
 
	var wood_mat := _make_material(Color("#3f3930"), 0.9)
	for x in range(-35, 36, 3):
		_add_box_to(fence, Vector3(0.12, 1.1, 0.12), Vector3(float(x), 0.55, 0.0), wood_mat.albedo_color)
	
	_add_box_to(fence, Vector3(72.0, 0.1, 0.05), Vector3(0.0, 0.9, 0.06), wood_mat.albedo_color)
	_add_box_to(fence, Vector3(72.0, 0.1, 0.05), Vector3(0.0, 0.4, 0.06), wood_mat.albedo_color)
 
func _build_fog_banks() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4471

	# ==========================================================
	# NIEBLA BASE A LO LARGO DE TODO EL BOSQUE
	#
	# No cubrimos el centro del escenario.
	# Creamos bandas a izquierda y derecha del camino.
	# ==========================================================

	var sample_count: int = 16

	for i in range(sample_count):
		var t: float = float(i) / float(sample_count - 1)

		var z: float = lerpf(-60.0, 18.0, t)
		var path_x: float = _path_x_at_z(z)

		# Cuanto más nos alejamos hacia el fondo,
		# más densidad general queremos.
		var distance_factor: float = smoothstep(0.0, 1.0, t)

		# ------------------------------------------------------
		# LADO IZQUIERDO
		# ------------------------------------------------------

		_add_fog_strip(
		rng,
	path_x - 8.0,
	z,
	6.0,
	8.0,
	8.0,
	lerpf(0.025, 0.09, distance_factor)
)

		_add_fog_strip(
			rng,
			path_x - 13.0,
			z,
			7.0,
			10.0,
			8.0,
			lerpf(0.08, 0.20, distance_factor)
		)

		_add_fog_strip(
			rng,
			path_x - 21.0,
			z,
			9.0,
			13.0,
			10.0,
			lerpf(0.16, 0.34, distance_factor)
		)

		# ------------------------------------------------------
		# LADO DERECHO
		# ------------------------------------------------------

		_add_fog_strip(
	rng,
	path_x + 8.0,
	z,
	6.0,
	8.0,
	8.0,
	lerpf(0.025, 0.09, distance_factor)
)

		_add_fog_strip(
			rng,
			path_x + 13.0,
			z,
			7.0,
			10.0,
			8.0,
			lerpf(0.08, 0.20, distance_factor)
		)

		_add_fog_strip(
			rng,
			path_x + 21.0,
			z,
			9.0,
			13.0,
			10.0,
			lerpf(0.16, 0.34, distance_factor)
		)

	# ==========================================================
	# NIEBLA IRREGULAR EN LOS BORDES
	#
	# Rompemos la geometría demasiado rectangular con
	# volúmenes adicionales aleatorios.
	# ==========================================================

	for i in range(60):
		var z: float = rng.randf_range(-60.0, 20.0)
		var path_x: float = _path_x_at_z(z)

		var side := -1.0 if rng.randf() < 0.5 else 1.0

		# Nunca colocamos estas masas demasiado cerca del camino.
		var lateral_distance: float = rng.randf_range(16.0, 32.0)
		var x: float = path_x + side * lateral_distance

		var density_distance: float = inverse_lerp(8.0, 28.0, lateral_distance)
		var density: float = lerpf(0.08, 0.34, density_distance)

		var width: float = rng.randf_range(5.0, 12.0)
		var height: float = rng.randf_range(4.0, 9.0)
		var depth: float = rng.randf_range(5.0, 15.0)

		var fog_half_width: float = width * 0.5

		if absf(x - path_x) - fog_half_width < 10.0:
			continue

		# Oscilación aleatoria para que el borde no parezca
		# una muralla perfectamente alineada.
		x += rng.randf_range(-3.5, 3.5)
		var fog_z := z + rng.randf_range(-4.0, 4.0)
		var fog_y := rng.randf_range(0.5, 4.5)

		_add_custom_fog_volume(
			Vector3(x, fog_y, fog_z),
			Vector3(width, height, depth),
			density,
			rng
		)
		# ==========================================================
	# PAREDES DE NIEBLA EN LOS BORDES DEL MAPA
	# Evitan que se vea dónde termina el escenario.
	# ==========================================================

	_add_map_edge_fog(
		Vector3(-43.0, 4.0, -27.0),
		Vector3(14.0, 12.0, 105.0),
		0.48,
		rng
	)

	_add_map_edge_fog(
		Vector3(43.0, 4.0, -27.0),
		Vector3(14.0, 12.0, 105.0),
		0.48,
		rng
	)
	_add_map_edge_fog(
		Vector3(-47.0, 4.0, 2.8),
		Vector3(15.0, 12.0, 20.0),
		0.72,
		rng
	)

	_add_map_edge_fog(
		Vector3(47.0, 4.0, 2.8),
		Vector3(15.0, 12.0, 20.0),
		0.72,
		rng
	)
	
		# ==========================================================
	# TELÓN DE NIEBLA SOBRE EL MAR
	# Oculta completamente el final del escenario detrás
	# del jugador.
	# ==========================================================

	_add_map_edge_fog(
		Vector3(0.0, 4.5, 38.0),
		Vector3(120.0, 16.0, 28.0),
		0.60,
		rng
	)

	_add_map_edge_fog(
		Vector3(0.0, 5.5, 50.0),
		Vector3(130.0, 18.0, 24.0),
		0.72,
		rng
	)
	# ==========================================================
	# NIEBLA MUY LEJANA
	#
	# Sirve para cerrar visualmente el bosque y que el fondo
	# desaparezca progresivamente.
	# ==========================================================
		# ==========================================================
	# PARED DE NIEBLA EXTREMADAMENTE DENSA EN LOS EXTREMOS
	# DE LA CARRETERA.
	#
	# La carretera va de X=-30 a X=30.
	# Estas masas deben impedir ver el final de la carretera
	# y cualquier terreno que haya detrás.
	# ==========================================================

	_add_map_edge_fog(
		Vector3(-34.0, 4.5, 2.8),
		Vector3(18.0, 14.0, 18.0),
		1.20,
		rng
	)

	_add_map_edge_fog(
		Vector3(34.0, 4.5, 2.8),
		Vector3(18.0, 14.0, 18.0),
		1.20,
		rng
	)

	# Segunda capa, todavía más alejada.
	_add_map_edge_fog(
		Vector3(-45.0, 5.0, 2.8),
		Vector3(20.0, 18.0, 24.0),
		1.40,
		rng
	)

	_add_map_edge_fog(
		Vector3(45.0, 5.0, 2.8),
		Vector3(20.0, 18.0, 24.0),
		1.40,
		rng
	)
	_add_map_edge_fog(
		Vector3(-33.0, 7.0, 2.8),
		Vector3(12.0, 20.0, 35.0),
		1.00,
		rng
	)

	_add_map_edge_fog(
		Vector3(33.0, 7.0, 2.8),
		Vector3(12.0, 20.0, 35.0),
		1.00,
		rng
	)
		# ==========================================================
	# NIEBLA EXTRA ENTRE LAS FILAS EXTERIORES DE ÁRBOLES
	# ==========================================================

	for i in range(35):
		var z: float = rng.randf_range(-60.0, 18.0)
		var path_x: float = _path_x_at_z(z)

		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var distance := rng.randf_range(24.0, 38.0)

		var x: float = path_x + side * distance

		if absf(x) > 42.0:
			continue

		var width := rng.randf_range(6.0, 11.0)
		var height := rng.randf_range(7.0, 14.0)
		var depth := rng.randf_range(8.0, 18.0)

		_add_custom_fog_volume(
			Vector3(
				x + rng.randf_range(-2.0, 2.0),
				rng.randf_range(2.0, 6.0),
				z + rng.randf_range(-3.0, 3.0)
			),
			Vector3(width, height, depth),
			rng.randf_range(0.20, 0.48),
			rng
		)
		var closing_fog := FogVolume.new()
		closing_fog.name = "ForestClosingFog"
		closing_fog.size = Vector3(90.0, 14.0, 10.0)
		closing_fog.position = Vector3(0.0, 4.0, -63.0)

		var closing_mat := FogMaterial.new()
		closing_mat.density = 0.55
		closing_mat.albedo = Color("#aeb2af")
		closing_mat.emission = Color("#858985")
		closing_mat.edge_fade = 0.85

		closing_fog.material = closing_mat
		add_child(closing_fog)

func _add_map_edge_fog(
	pos: Vector3,
	size: Vector3,
	density: float,
	rng: RandomNumberGenerator
) -> void:

	var fog := FogVolume.new()

	fog.name = "MapEdgeFog"
	fog.position = pos
	fog.size = size

	fog.rotation = Vector3(
		rng.randf_range(-0.04, 0.04),
		rng.randf_range(-0.08, 0.08),
		rng.randf_range(-0.04, 0.04)
	)

	var mat := FogMaterial.new()
	mat.density = density * 1.15  
	mat.albedo = Color("#b7bbb8")
	mat.emission = Color("#8f9490")
	mat.edge_fade = 0.75

	fog.material = mat
	add_child(fog)

func _add_fog_strip(
	rng: RandomNumberGenerator,
	x: float,
	z: float,
	width: float,
	height: float,
	depth: float,
	density: float
) -> void:

	var final_x: float = x + rng.randf_range(-1.0, 1.0)
	var final_z: float = z + rng.randf_range(-1.5, 1.5)
	var final_width: float = width * rng.randf_range(0.85, 1.15)
	var final_height: float = height * rng.randf_range(0.85, 1.15)
	var final_depth: float = depth * rng.randf_range(0.85, 1.15)

	# ==========================================================
	# PROTECCIÓN REAL DEL SENDERO
	#
	# Tenemos en cuenta la mitad del ancho del FogVolume.
	# Así ningún volumen puede invadir la zona limpia.
	# ==========================================================

	var path_x: float = _path_x_at_z(final_z)

	var fog_half_width: float = final_width * 0.5
	var distance_to_path: float = absf(final_x - path_x)

	const PATH_FOG_CLEARANCE: float = 10.0

	if distance_to_path - fog_half_width < PATH_FOG_CLEARANCE:
		return

	_add_custom_fog_volume(
		Vector3(
			final_x,
			rng.randf_range(1.0, 4.0),
			final_z
		),
		Vector3(
			final_width,
			final_height,
			final_depth
		),
		density,
		rng
	)


func _add_custom_fog_volume(
	pos: Vector3,
	size: Vector3,
	density: float,
	rng: RandomNumberGenerator
) -> void:

	var fog := FogVolume.new()

	fog.name = "FogVolume"
	fog.size = size
	fog.position = pos

	fog.rotation = Vector3(
		rng.randf_range(-0.12, 0.12),
		rng.randf_range(0.0, TAU),
		rng.randf_range(-0.12, 0.12)
	)

	var fog_mat := FogMaterial.new()

	fog_mat.density = density
	fog_mat.albedo = Color("#b4b8b6")
	fog_mat.emission = Color("#999d9a")
	fog_mat.edge_fade = rng.randf_range(0.65, 1.0)

	fog.material = fog_mat

	add_child(fog)


func _build_fog_ring(
	rng: RandomNumberGenerator,
	x_pos: float,
	count: int,
	density_min: float,
	density_max: float,
	z_start: float,
	z_end: float
) -> void:
	var z_step: float = (z_end - z_start) / float(count)

	for i in range(count):
		var fog := FogVolume.new()

		var w: float = rng.randf_range(6.0, 12.0)
		var h: float = rng.randf_range(5.0, 10.0)
		var d: float = rng.randf_range(10.0, 18.0)
		fog.size = Vector3(w, h, d)

		var base_z: float = z_start + z_step * float(i) + z_step * 0.5
		var offset_x: float = rng.randf_range(-4.0, 4.0)
		var offset_y: float = rng.randf_range(-1.5, 4.0)
		var offset_z: float = rng.randf_range(-z_step * 0.4, z_step * 0.4)

		fog.position = Vector3(x_pos + offset_x, 2.0 + offset_y, base_z + offset_z)
		fog.rotation = Vector3(
			rng.randf_range(-0.2, 0.2),
			rng.randf_range(0.0, TAU),
			rng.randf_range(-0.2, 0.2)
		)

		var fog_mat := FogMaterial.new()
		fog_mat.density = rng.randf_range(density_min, density_max)
		fog_mat.albedo = Color("#b4b8b6")
		fog_mat.emission = Color("#b4b8b6")
		fog_mat.edge_fade = rng.randf_range(0.6, 1.0)
		fog.material = fog_mat

		add_child(fog)



func _build_forest() -> void:
	# _mid_tree_transforms necesita una sub-lista por cada especie de árbol
	# ANTES de que _queue_mid_tree() empiece a hacer append() en índices
	# concretos; si no, cada llamada intenta acceder a un índice fuera de
	# rango de un array vacío (error en cascada, una vez por árbol de fondo).
	_mid_tree_transforms.resize(tree_template_meshes.size())
	for i in range(_mid_tree_transforms.size()):
		_mid_tree_transforms[i] = []

	var rng := RandomNumberGenerator.new()
	rng.seed = 193847
	var tree_index: int = 0

	# Más filas y más profundidad hacia los laterales.
	for row in range(24):
		var z: float = -7.0 - float(row) * 3.7

		# Primera línea más cerca del sendero.
		var side_offset: float = 4.8 + float(row % 4) * 0.7

		for side in [-1.0, 1.0]:
			# Más árboles por fila.
			var count: int = 4 if row < 8 else 5

			for col in range(count):
				var zz: float = z + rng.randf_range(-2.2, 2.2)

				var x: float = _path_x_at_z(zz) + side * (
					side_offset
					+ float(col) * 3.8
					+ rng.randf_range(-1.0, 1.0)
				)

				if _is_reserved_ground(x, zz, 1.2):
					continue

				if _is_too_close_to_path(x, zz, 3.0):
					continue

				# Filas cercanas al sendero: árboles individuales,
				# con viento y colisión, corte de visibilidad a 70m.
				_add_glb_tree(
					Vector3(x, 0.0, zz),
					rng.randf_range(1.0, 1.45),
					tree_index,
					rng,
					true,
					70.0
				)

				tree_index += 1

	# Líneas exteriores adicionales.
	for row in range(7):
		var z_back: float = -9.0 - float(row) * 4.2

		for side in [-1.0, 1.0]:
			for col in range(4):
				var distance: float = 18.0 + float(col) * 4.0
				var x_back: float = _path_x_at_z(z_back) + side * (
					distance + rng.randf_range(-1.8, 1.8)
				)

				var zz_back: float = z_back + rng.randf_range(-2.0, 2.0)

				if _is_reserved_ground(x_back, zz_back, 1.6):
					continue

				if _is_too_close_to_path(x_back, zz_back, 3.5):
					continue

				# Estos árboles todavía están dentro de la zona visible antes de la niebla.
				# Se mantienen en 3D mediante MultiMesh para evitar el efecto de árbol plano
				# y el giro del billboard cuando el jugador cambia de dirección.
				_queue_mid_tree(
					Vector3(x_back, 0.0, zz_back),
					rng.randf_range(1.0, 1.45),
					rng
				)

				tree_index += 1

	# Árboles de fondo cercanos: siguen siendo 3D, pero en MultiMesh.
	_finalize_mid_tree_multimeshes()

	# No usamos impostores 2D en esta franja para evitar que los árboles
	# empiecen a girar antes de entrar en la niebla.
	_finalize_bg_tree_multimeshes()

var _mid_tree_transforms: Array[Array] = []  # una lista por especie

func _queue_mid_tree(pos: Vector3, scale_factor: float, rng: RandomNumberGenerator) -> void:
	_tree_positions.append(pos)

	var species_idx: int = rng.randi_range(0, tree_scenes.size() - 1)
	var bury_depth: float = rng.randf_range(0.32, 0.55) * scale_factor
	var y_rot: float = rng.randf_range(-PI, PI)

	var t := Transform3D()
	t = t.rotated(Vector3.UP, y_rot)
	t.basis = t.basis.scaled(Vector3.ONE * scale_factor)
	t.origin = pos + Vector3(0.0, -bury_depth, 0.0)

	_mid_tree_transforms[species_idx].append(t)

	# Sigue siendo colisionable: el jugador puede llegar hasta esta zona.
	var body := StaticBody3D.new()
	body.position = t.origin
	body.rotation.y = y_rot
	add_child(body)
	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.5 * scale_factor
	shape.height = 6.0 * scale_factor
	col.shape = shape
	col.position.y = shape.height * 0.5
	body.add_child(col)

func _finalize_mid_tree_multimeshes() -> void:
	for species_idx in range(tree_template_meshes.size()):
		var transforms: Array = _mid_tree_transforms[species_idx]
		if transforms.is_empty():
			continue

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = tree_template_meshes[species_idx]
		mm.instance_count = transforms.size()
		for i in range(transforms.size()):
			mm.set_instance_transform(i, transforms[i])

		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		# Son árboles de fondo: sin sombra para conservar el presupuesto de GPU.
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 75.0
		mmi.visibility_range_end_margin = 8.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi)	

func _is_too_close_to_path(x: float, z: float, margin: float = 2.3) -> bool:
	var path_x: float = _path_x_at_z(z)
	return absf(x - path_x) < margin
	
func _build_bus_shelter() -> void:
	var shelter := StaticBody3D.new()
	shelter.name = "BusShelter"
	shelter.position = Vector3(4.6, 0.0, -3.2)
	shelter.rotation.y = -PI / 2.0
	add_child(shelter)
 
	var frame_mat := _make_material(Color("#30383a"), 0.85)
	var roof_mat := _make_material(Color("#3b4546"), 0.9)
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.48, 0.60, 0.60, 0.28)
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.roughness = 0.25
 
	var rear_col := CollisionShape3D.new()
	var rear_shape := BoxShape3D.new()
	rear_shape.size = Vector3(0.06, 1.95, 3.55)
	rear_col.shape = rear_shape
	rear_col.position = Vector3(-1.0, 1.22, 0.0)
	shelter.add_child(rear_col)
 
	for z_off in [-1.75, 1.75]:
		var side_col := CollisionShape3D.new()
		var side_shape := BoxShape3D.new()
		side_shape.size = Vector3(2.0, 1.95, 0.06)
		side_col.shape = side_shape
		side_col.position = Vector3(0.0, 1.22, z_off)
		shelter.add_child(side_col)
 
	var bench_col := CollisionShape3D.new()
	var bench_shape := BoxShape3D.new()
	bench_shape.size = Vector3(0.55, 0.72, 3.0)
	bench_col.shape = bench_shape
	bench_col.position = Vector3(-0.45, 0.36, 0.0)
	shelter.add_child(bench_col)

	# Área de interacción para sentarse (paso "E"). Es hija del banco así
	# que hereda su posición y rotación, no hace falta recalcular nada.
	bench_interact_area = Area3D.new()
	bench_interact_area.name = "BenchInteractArea"
	bench_interact_area.position = Vector3(-0.45, 0.9, 0.0)
	var bench_area_shape := CollisionShape3D.new()
	var bench_area_box := BoxShape3D.new()
	bench_area_box.size = Vector3(1.6, 1.8, 3.6)
	bench_area_shape.shape = bench_area_box
	bench_interact_area.add_child(bench_area_shape)
	bench_interact_area.body_entered.connect(func(b: Node3D) -> void:
		if b == player:
			_player_near_bench = true
	)
	bench_interact_area.body_exited.connect(func(b: Node3D) -> void:
		if b == player:
			_player_near_bench = false
	)
	shelter.add_child(bench_interact_area)
 
	for z_off in [-1.8, 1.8]:
		_add_box_to(shelter, Vector3(0.14, 2.35, 0.14), Vector3(-1.05, 1.18, z_off), frame_mat.albedo_color)
		_add_box_to(shelter, Vector3(0.14, 2.35, 0.14), Vector3(1.05, 1.18, z_off), frame_mat.albedo_color)
	_add_box_to(shelter, Vector3(0.14, 2.35, 0.14), Vector3(-1.05, 1.18, 0.0), frame_mat.albedo_color)
	_add_box_to(shelter, Vector3(2.55, 0.16, 4.15), Vector3(0.0, 2.42, 0.0), roof_mat.albedo_color)
 
	var rear := _add_box_to(shelter, Vector3(0.06, 1.95, 3.55), Vector3(-1.0, 1.22, 0.0), Color.WHITE)
	rear.material_override = glass_mat
	for z_off in [-1.75, 1.75]:
		var side := _add_box_to(shelter, Vector3(2.0, 1.95, 0.06), Vector3(0.0, 1.22, z_off), Color.WHITE)
		side.material_override = glass_mat
 
	_add_box_to(shelter, Vector3(0.55, 0.12, 3.0), Vector3(-0.45, 0.72, 0.0), Color("#74543b"))
	for z_off in [-1.15, 1.15]:
		_add_box_to(shelter, Vector3(0.18, 0.68, 0.18), Vector3(-0.45, 0.36, z_off), frame_mat.albedo_color)
	_add_box_to(shelter, Vector3(2.7, 0.12, 4.45), Vector3(0.0, 0.0, 0.0), Color("#696b63"))
 
func _build_shelter_ground_patch() -> void:
	# El área reservada para la marquesina (_is_reserved_ground) no lleva
	# hierba, pero antes se quedaba como una plataforma plana de un solo
	# color: se leía como un "hueco" claro en vez de una zona de tierra
	# compactada / grava, que es lo que tendría junto a una parada real.
	var patch_noise := FastNoiseLite.new()
	patch_noise.seed = 909
	patch_noise.frequency = 0.9
	patch_noise.noise_type = FastNoiseLite.TYPE_PERLIN

	var margin: float = 0.35  # se extiende un poco más allá del rectángulo excluido
	var min_x: float = SHELTER_GROUND_MIN_X - margin
	var max_x: float = SHELTER_GROUND_MAX_X + margin
	var min_z: float = SHELTER_GROUND_MIN_Z - margin
	var max_z: float = SHELTER_GROUND_MAX_Z + margin

	var base_color := Color("#5c5a52")   # tierra/grava compactada
	var variant_color := Color("#726f63")

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var step: float = 0.5
	var y: float = -0.048  # justo por encima del suelo base, igual que el camino

	var ix: float = min_x
	while ix < max_x:
		var iz: float = min_z
		while iz < max_z:
			var x0: float = ix
			var x1: float = min(ix + step, max_x)
			var z0: float = iz
			var z1: float = min(iz + step, max_z)

			var n: float = patch_noise.get_noise_2d((x0 + x1) * 0.5, (z0 + z1) * 0.5)
			var t: float = clamp(n * 0.5 + 0.5, 0.0, 1.0)
			var col: Color = base_color.lerp(variant_color, t)

			var p00 := Vector3(x0, y, z0)
			var p10 := Vector3(x1, y, z0)
			var p01 := Vector3(x0, y, z1)
			var p11 := Vector3(x1, y, z1)

			for p in [p00, p10, p01, p10, p11, p01]:
				st.set_normal(Vector3.UP)
				st.set_color(col)
				st.add_vertex(p)

			iz += step
		ix += step

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "ShelterGroundPatch"
	mesh_instance.mesh = st.commit()
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mesh_instance.material_override = mat
	add_child(mesh_instance)

	# La marquesina queda limpia: no colocamos piedras dentro de su plataforma.

func _scatter_far_ground_grass(count: int, rng: RandomNumberGenerator) -> void:
	# Cubre la franja entre NEAR_GRASS_LATERAL_LIMIT y FAR_GRASS_LATERAL_LIMIT,
	# justo donde están los troncos de los árboles cercanos, que antes se
	# quedaban con el suelo pelado debajo (la niebla cortaba la hierba
	# antes de llegar hasta ahí). Usamos una malla mucho más barata
	# (opaca, sin alpha-scissor, footprint más grande por instancia) para
	# no repetir el coste de overdraw de la hierba GLB cercana al camino.
	var mesh := _make_grass_tuft_mesh(4, 0.42, 0.62, 0.6, 0.05)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count

	var placed := 0
	var attempts := 0
	while placed < count and attempts < count * 5:
		attempts += 1
		var x: float = rng.randf_range(-41.0, 41.0)
		var z: float = rng.randf_range(-57.0, -0.25)

		if _grass_in_far_fog_exclusion(x, z):
			continue

		var path_x: float = _path_x_at_z(z)
		var lateral_distance: float = absf(x - path_x)

		# Solo queremos esta capa barata a partir de donde termina
		# la hierba densa/cara, para no duplicar instancias sobre la
		# misma zona.
		if lateral_distance <= NEAR_GRASS_LATERAL_LIMIT:
			continue

		if _is_reserved_ground(x, z, 0.04):
			continue

		var t := Transform3D()
		t = t.rotated(Vector3.UP, rng.randf_range(0.0, TAU))
		var s: float = rng.randf_range(0.8, 1.3)
		t.basis = t.basis.scaled(Vector3(s, s * rng.randf_range(0.8, 1.15), s))
		t.origin = Vector3(x, 0.0, z)
		mm.set_instance_transform(placed, t)
		placed += 1

	if placed < count:
		mm.instance_count = placed

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 55.0
	mmi.visibility_range_end_margin = 10.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)

func _scatter_path_edge_fringe(rng: RandomNumberGenerator) -> void:
	# El corte entre camino y hierba quedaba demasiado limpio y ancho
	# (una franja completamente pelada). En un sendero real la hierba
	# invade el borde de forma irregular: unas matas se meten dentro
	# del camino, otras se quedan fuera. Esta pasada añade matas bajas
	# y dispersas específicamente en el borde, algunas invadiendo hasta
	# un 55% del ancho real del camino en ese punto.
	var mesh: ArrayMesh = grass_template_meshes[0] if grass_template_meshes.size() > 0 else null
	if mesh == null:
		return

	var count: int = 1500
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count

	var placed := 0
	var attempts := 0
	while placed < count and attempts < count * 10:
		attempts += 1
		var z: float = rng.randf_range(-57.0, -0.25)
		if z <= -54.0:
			continue

		var path_x: float = _path_x_at_z(z)
		var half_w: float = _path_half_width_at(z)

		# Nos movemos en una banda estrecha alrededor del borde real
		# del camino: desde un poco dentro de él hasta un poco fuera.
		var edge_offset: float = rng.randf_range(-half_w * 0.70, half_w * 0.55 + 0.65)
		var side: float = 1.0 if rng.randf() < 0.5 else -1.0
		var x: float = path_x + side * (half_w + edge_offset)

		if _is_reserved_ground(x, z, 0.05):
			continue
		if _too_close_to_tree(x, z, 0.25):
			continue

		var t := Transform3D()
		t = t.rotated(Vector3.UP, rng.randf_range(0.0, TAU))
		var s: float = rng.randf_range(0.52, 0.82)  # más bajas que la hierba normal, como pisoteadas
		t.basis = t.basis.scaled(Vector3(s, s * rng.randf_range(0.7, 1.0), s))
		t.origin = Vector3(x, 0.0, z)
		mm.set_instance_transform(placed, t)
		placed += 1

	if placed < count:
		mm.instance_count = placed

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 55.0
	mmi.visibility_range_end_margin = 8.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)

func _build_ground_detail() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 55321

	# --------------------------------------------------------
	# Cobertura barata: mucha hierba baja hecha con triángulos
	# simples. Esta es la que rellena los huecos sin cargar
	# la GPU con miles de GLB pesados.
	# --------------------------------------------------------
	_scatter_low_poly_ground_grass(7600, rng)

	# Más cantidad de las especies que conservamos.
	# El green flowering ya no se carga ni se instancia.
	_scatter_glb_grass(0, 1050, 0.26, 0.95, 1.12, rng, 40.0) # grass base (incluye la cuota que tenía pincushion)
	_scatter_glb_grass(2, 190,  0.34, 0.92, 1.10, rng, 36.0) # snail vine
	_scatter_path_edge_fringe(rng)
	_scatter_far_ground_grass(4600, rng)

	_scatter_stones(rng, 70)

func _scatter_low_poly_ground_grass(count: int, rng: RandomNumberGenerator) -> void:
	# Cobertura por cuadrícula con jitter: evita los huecos grandes
	# que aparecían con una distribución totalmente aleatoria.
	# Sigue siendo una sola MultiMesh y es barata para la GPU.
	var mesh := _make_grass_tuft_mesh(7, 0.48, 0.78, 0.45, 0.035)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count

	var placed := 0
	var half_x: float = 40.5
	var min_z: float = -55.5
	var max_z: float = -0.25

	var cell_x: int = int(ceil((half_x * 2.0) / GROUND_GRASS_CELL_SIZE))
	var cell_z: int = int(ceil((max_z - min_z) / GROUND_GRASS_CELL_SIZE))

	# Recorremos el terreno en celdas para que la cobertura sea uniforme.
	# El jitter evita el aspecto de cuadrícula perfecta.
	for ix in range(cell_x):
		if placed >= count:
			break

		for iz in range(cell_z):
			if placed >= count:
				break

			var x: float = -half_x + (float(ix) + 0.5) * GROUND_GRASS_CELL_SIZE
			var z: float = min_z + (float(iz) + 0.5) * GROUND_GRASS_CELL_SIZE

			# Dos pequeños desplazamientos para romper la regularidad.
			x += rng.randf_range(-0.28, 0.28)
			z += rng.randf_range(-0.28, 0.28)

			# Un porcentaje pequeño de celdas se deja libre para que
			# sigan apareciendo parches de suelo natural (ahora bajo,
			# porque el suelo ya no es un color plano: un pequeño
			# porcentaje de "huecos" se ve como césped corto, no como
			# tierra pelada).
			if rng.randf() < 0.04:
				continue

			if _grass_in_fog_exclusion(x, z):
				continue

			var path_x: float = _path_x_at_z(z)
			var lateral_distance: float = absf(x - path_x)

			# Ahora la vegetación entra claramente hacia el borde REAL del
			# sendero (mismo ruido que _build_path()), no un margen fijo.
			if lateral_distance < _path_half_width_at(z) + PATH_VEGETATION_MARGIN:
				continue

			if _is_reserved_ground(x, z, 0.04):
				continue

			var t := Transform3D()
			t = t.rotated(Vector3.UP, rng.randf_range(0.0, TAU))
			var s: float = rng.randf_range(0.82, 1.24)
			t.basis = t.basis.scaled(
				Vector3(
					s,
					s * rng.randf_range(0.86, 1.20),
					s
				)
			)
			t.origin = Vector3(x, 0.0, z)
			mm.set_instance_transform(placed, t)
			placed += 1

	mm.instance_count = placed

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 55.0
	mmi.visibility_range_end_margin = 10.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#33452f")
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mmi.material_override = mat

	add_child(mmi)

func _make_grass_tuft_mesh(blade_count: int, height_min: float, height_max: float, lean_factor: float, width: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(blade_count):
		var ang: float = (TAU / float(blade_count)) * float(i) + randf_range(-0.4, 0.4)
		var dir: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
		var height: float = randf_range(height_min, height_max)
		var lean: Vector3 = dir * height * lean_factor
		var perp: Vector3 = Vector3(-dir.z, 0.0, dir.x) * width
		var base_l: Vector3 = dir * 0.01 + perp
		var base_r: Vector3 = dir * 0.01 - perp
		var tip: Vector3 = Vector3(0.0, height, 0.0) + lean
		st.set_normal(Vector3.UP)
		st.add_vertex(base_l)
		st.add_vertex(base_r)
		st.add_vertex(tip)
	return st.commit()
 
func _make_weed_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(3):
		var ang: float = randf_range(0.0, TAU)
		var dir: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
		var height: float = randf_range(0.32, 0.58)
		var lean: Vector3 = dir * height * 0.5
		var perp: Vector3 = Vector3(-dir.z, 0.0, dir.x) * 0.014
		var base_l: Vector3 = dir * 0.012 + perp
		var base_r: Vector3 = dir * 0.012 - perp
		var tip: Vector3 = Vector3(0.0, height, 0.0) + lean
		st.set_normal(Vector3.UP)
		st.add_vertex(base_l)
		st.add_vertex(base_r)
		st.add_vertex(tip)
	return st.commit()
 
func _too_close_to_tree(x: float, z: float, min_dist: float) -> bool:
	for tp in _tree_positions:
		if Vector2(tp.x, tp.z).distance_to(Vector2(x, z)) < min_dist:
			return true
	return false
 
# Huella real de la plataforma de la marquesina en coordenadas de mundo.
# La estructura está centrada en (4.6, -3.2) y rotada -90°, por lo que
# la plataforma ocupa aproximadamente x=[2.3, 6.9], z=[-4.6, -1.8].
const SHELTER_GROUND_MIN_X: float = 2.25
const SHELTER_GROUND_MAX_X: float = 6.95
const SHELTER_GROUND_MIN_Z: float = -4.70
const SHELTER_GROUND_MAX_Z: float = -1.70

func _is_reserved_ground(x: float, z: float, margin: float = 0.0) -> bool:
	if z >= -0.05 - margin: 
		return true
	if x >= SHELTER_GROUND_MIN_X - margin and x <= SHELTER_GROUND_MAX_X + margin \
	and z >= SHELTER_GROUND_MIN_Z - margin and z <= SHELTER_GROUND_MAX_Z + margin:
		return true
	return false
 
const NEAR_GRASS_LATERAL_LIMIT: float = 13.5   # límite de la hierba "cara" (GLB + tuft denso)
const FAR_GRASS_LATERAL_LIMIT: float = 21.0    # cubre hasta donde llegan los árboles cercanos
const FOG_CLOSE_Z: float = -54.0

func _grass_in_fog_exclusion(x: float, z: float) -> bool:
	# La niebla de cierre del bosque está alrededor de z = -63.
	# Quitamos la vegetación bastante antes de entrar en esa zona
	# para no gastar GPU en elementos que no se van a ver.
	if z <= FOG_CLOSE_Z:
		return true

	var path_x: float = _path_x_at_z(z)
	var lateral_distance: float = absf(x - path_x)

	# Solo aplicamos el límite "caro" (13.5) a esta función; la capa
	# barata de relleno lejano (_scatter_far_ground_grass) usa su
	# propio límite más amplio para no dejar los árboles cercanos
	# con el suelo pelado debajo.
	if lateral_distance > NEAR_GRASS_LATERAL_LIMIT:
		return true

	return false

func _grass_in_far_fog_exclusion(x: float, z: float) -> bool:
	if z <= FOG_CLOSE_Z:
		return true
	var path_x: float = _path_x_at_z(z)
	var lateral_distance: float = absf(x - path_x)
	if lateral_distance > FAR_GRASS_LATERAL_LIMIT:
		return true
	return false

func _scatter_multimesh(mesh: ArrayMesh, tint: Color, count: int, tree_gap: float, scale_variance: float, rng: RandomNumberGenerator) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
 
	var placed := 0
	var attempts := 0
	while placed < count and attempts < count * 6:
		attempts += 1
		var x: float = rng.randf_range(-43.0, 43.0)
		var z: float = rng.randf_range(-73.0, 23.0)
		if absf(x - _path_x_at_z(z)) < 2.0 or _is_reserved_ground(x, z, 0.15) or _too_close_to_tree(x, z, tree_gap):
			continue
 
		var t := Transform3D()
		t = t.rotated(Vector3.UP, rng.randf_range(0.0, TAU))
		var s: float = rng.randf_range(1.0 - scale_variance * 0.3, 1.0 + scale_variance)
		t.basis = t.basis.scaled(Vector3(s, s * rng.randf_range(0.85, 1.2), s))
		t.origin = Vector3(x, 0.0, z)
		mm.set_instance_transform(placed, t)
		placed += 1
 
	if placed < count: mm.instance_count = placed
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mmi.material_override = mat
	add_child(mmi)
 
func _scatter_stones(rng: RandomNumberGenerator, count: int) -> void:
	var placed := 0
	var attempts := 0
	while placed < count and attempts < count * 6:
		attempts += 1
		var x: float = rng.randf_range(-40.0, 40.0)
		var z: float = rng.randf_range(-70.0, 20.0)
		if absf(x - _path_x_at_z(z)) < 1.7 or _is_reserved_ground(x, z, 0.15) or _too_close_to_tree(x, z, 0.9):
			continue
		var scale_factor: float = rng.randf_range(0.06, 0.22)
		_add_rock(Vector3(x, scale_factor * 0.35, z), scale_factor, rng)
		placed += 1
 
func _add_rock(pos: Vector3, scale_factor: float, rng: RandomNumberGenerator) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base_pts: Array[Vector3] = [
		Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1),
		Vector3(-1, 0, 0), Vector3(0, 0, -1), Vector3(0, -0.4, 0)
	]
	var pts: Array[Vector3] = []
	for p in base_pts:
		pts.append((p + Vector3(rng.randf_range(-0.18, 0.18), rng.randf_range(-0.12, 0.12), rng.randf_range(-0.18, 0.18))) * scale_factor)
 
	var faces: Array = [[0,1,2], [0,2,3], [0,3,4], [0,4,1], [5,2,1], [5,3,2], [5,4,3], [5,1,4]]
	for f in faces:
		var n: Vector3 = (pts[f[1]] - pts[f[0]]).cross(pts[f[2]] - pts[f[0]]).normalized()
		for i in range(3):
			st.set_normal(n)
			st.add_vertex(pts[f[i]])
 
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position = pos
	mi.rotation.y = rng.randf_range(0.0, TAU)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#6b6a63").lerp(Color("#8a7f6d"), rng.randf_range(0.0, 1.0))
	mat.roughness = 1.0
	mi.material_override = mat
	add_child(mi)
	return mi
 
func _add_conifer_tree(pos: Vector3, scale_factor: float, seed_value: int, rng: RandomNumberGenerator) -> StaticBody3D:
	_tree_positions.append(pos)
	var tree := StaticBody3D.new()
	tree.name = "Conifer_%03d" % seed_value
	tree.position = pos
	tree.rotation.y = rng.randf_range(-PI, PI)
	add_child(tree)
 
	var trunk_height: float = 8.6 * scale_factor * rng.randf_range(0.8, 1.3)
	var trunk_radius: float = 0.34 * scale_factor * rng.randf_range(0.82, 1.22)
	var lean: Vector3 = Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)).normalized() * (rng.randf_range(0.08, 0.24) * (rng.randf_range(1.6, 2.3) if rng.randf() < 0.12 else 1.0)) * scale_factor
 
	var trunk_pts: Array[Vector3] = [
		Vector3(0, -0.2, 0),
		Vector3(lean.x * 0.15, trunk_height * 0.24, lean.z * 0.15),
		Vector3(lean.x * 0.45, trunk_height * 0.56, lean.z * 0.45),
		Vector3(lean.x, trunk_height * 0.82, lean.z),
		Vector3(lean.x * 1.18, trunk_height, lean.z * 1.18)
	]
 
	var wood_v := PackedVector3Array(); var wood_n := PackedVector3Array(); var wood_i := PackedInt32Array()
	_add_poly_cylinder(wood_v, wood_n, wood_i, trunk_pts, trunk_radius, 8)
 
	var green_v := PackedVector3Array(); var green_n := PackedVector3Array(); var green_i := PackedInt32Array()
	var level_count: int = rng.randi_range(9, 15)
	
	for level in range(level_count):
		var t: float = float(level) / float(level_count - 1)
		var trunk_center: Vector3 = Vector3(lean.x * t * 0.9, trunk_height * (rng.randf_range(0.14, 0.30) + t * rng.randf_range(0.55, 0.74)), lean.z * t * 0.9)
		var branch_count: int = rng.randi_range(5, 7) if level < int(level_count * 0.65) else max(rng.randi_range(5, 7) - 1, 3)
		var branch_len: float = lerpf(rng.randf_range(3.0, 4.4), rng.randf_range(0.9, 1.7), t) * scale_factor
		var branch_r: float = lerpf(0.145, 0.06, t) * scale_factor * rng.randf_range(0.82, 1.2)
		var angle_offset: float = rng.randf_range(-0.25, 0.25)
		
		for branch_id in range(branch_count):
			var ang: float = angle_offset + float(branch_id) / float(branch_count) * TAU + float(level) * 0.32
			var outward: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
			var end: Vector3 = trunk_center + outward * branch_len + Vector3(0, lerpf(0.45, 0.18, t) * scale_factor, 0)
			_add_poly_branch(wood_v, wood_n, wood_i, trunk_center, end, branch_r, 6)
 
			for fp in range(rng.randi_range(3, 5)):
				var point: Vector3 = trunk_center.lerp(end, 0.2 + float(fp) * (0.7 / float(rng.randi_range(3, 5) - 1)))
				_add_needle_spray(green_v, green_n, green_i, point, point + outward.lerp(Vector3.UP, 0.18).normalized() * 0.3, outward.lerp(Vector3.UP, 0.18).normalized(), scale_factor, rng)
 
			for sub in range(rng.randi_range(1, 3)):
				var twig_start: Vector3 = trunk_center.lerp(end, 0.35 + float(sub) * (0.5 / float(max(rng.randi_range(1, 3), 1))))
				var twig_dir: Vector3 = Vector3(cos(ang + (PI * 0.58 if sub % 2 == 0 else -PI * 0.58)), 0.12, sin(ang + (PI * 0.58 if sub % 2 == 0 else -PI * 0.58))).normalized()
				var twig_end: Vector3 = twig_start + twig_dir * (lerpf(0.9, 0.42, t) * scale_factor)
				_add_poly_branch(wood_v, wood_n, wood_i, twig_start, twig_end, branch_r * 0.44, 5)
				_add_needle_spray(green_v, green_n, green_i, twig_start, twig_end, twig_dir, scale_factor, rng)
			_add_needle_spray(green_v, green_n, green_i, end, end + outward * 0.32 + Vector3.UP * 0.03, outward, scale_factor, rng)
 
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _surface_arrays(wood_v, wood_n, wood_i))
	mesh.surface_set_material(0, wood_material)
	if not green_v.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _surface_arrays(green_v, green_n, green_i))
		mesh.surface_set_material(1, foliage_materials[rng.randi_range(0, foliage_materials.size() - 1)])
 
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	tree.add_child(visual)
 
	var collision := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = trunk_radius * 1.2
	shape.height = trunk_height * 0.9
	collision.shape = shape
	collision.position.y = trunk_height * 0.45
	tree.add_child(collision)
	return tree
 
func _add_poly_cylinder(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, points: Array[Vector3], radius: float, sides: int) -> void:
	for segment in range(points.size() - 1):
		_add_cylinder_segment(vertices, normals, indices, points[segment], points[segment + 1], radius * (1.0 - 0.12 * float(segment)), radius * (1.0 - 0.12 * float(segment + 1)), sides)
 
func _add_poly_branch(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, a: Vector3, b: Vector3, radius: float, sides: int) -> void:
	_add_cylinder_segment(vertices, normals, indices, a, b, radius, radius * 0.62, sides)
 
func _add_cylinder_segment(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, a: Vector3, b: Vector3, ra: float, rb: float, sides: int) -> void:
	var axis: Vector3 = (b - a).normalized()
	var side: Vector3 = axis.cross(Vector3.UP if abs(axis.y) < 0.95 else Vector3.RIGHT).normalized()
	var up: Vector3 = side.cross(axis).normalized()
	var base_index: int = vertices.size()
	for s in range(sides):
		var radial0: Vector3 = side * cos(TAU * float(s) / float(sides)) + up * sin(TAU * float(s) / float(sides))
		var radial1: Vector3 = side * cos(TAU * float(s + 1) / float(sides)) + up * sin(TAU * float(s + 1) / float(sides))
		vertices.append_array([a + radial0 * ra, a + radial1 * ra, b + radial1 * rb, b + radial0 * rb])
		normals.append_array([radial0, radial1, radial1, radial0])
		var q: int = base_index + s * 4
		indices.append_array([q, q+1, q+2, q+2, q+3, q])
 
func _add_needle_spray(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, base: Vector3, end: Vector3, direction: Vector3, scale_factor: float, rng: RandomNumberGenerator) -> void:
	var dir: Vector3 = direction.normalized()
	var side: Vector3 = dir.cross(Vector3.UP if abs(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	var up: Vector3 = side.cross(dir).normalized()
	
	for j in range(9):
		var ang: float = TAU * float(j) / 9.0 + rng.randf_range(-0.35, 0.35)
		var radial: Vector3 = (side * cos(ang) + up * sin(ang)).normalized()
		var center: Vector3 = base.lerp(end, rng.randf_range(0.35, 0.75)) + radial * (0.32 * scale_factor) * 0.2 + (Vector3(rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05)) * scale_factor)
		var tip: Vector3 = center + (dir * 0.14 + radial * (rng.randf_range(0.22, 0.4) * scale_factor) + Vector3.UP * rng.randf_range(-0.06, -0.01))
		var width: float = rng.randf_range(0.035, 0.055) * scale_factor
		_add_double_triangle(vertices, normals, indices, center + side * width, center - side * width, tip)
		_add_double_triangle(vertices, normals, indices, center - side * width, center + side * width, tip)
 
func _add_double_triangle(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a).normalized()
	var idx: int = vertices.size()
	vertices.append_array([a, b, c])
	normals.append_array([n, n, n])
	indices.append_array([idx, idx+1, idx+2])
 
func _surface_arrays(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array) -> Array:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays
 
func _build_bus() -> void:
	var bus_scene: PackedScene = load("res://assets/bus/bus.glb")

	if bus_scene == null:
		print("ERROR: No se pudo cargar el autobús.")
		return

	bus = Node3D.new()
	bus.name = "Bus"
	bus.position = Vector3(-10.0, 0.05, 2.8)
	bus.rotation.y = PI / 2.0
	add_child(bus)

	var bus_model := bus_scene.instantiate()
	bus_model.name = "BusModel"
	bus.add_child(bus_model)

	print("===== ESTRUCTURA DEL BUS =====")
	_print_node_tree(bus_model)
	print("===== FIN ESTRUCTURA =====")

	bus_model.scale = Vector3.ONE
	bus_model.position = Vector3.ZERO
	bus_model.rotation_degrees.y = 270.0

	bus_wheels.clear()
	bus_wheel_radii.clear()

	var wheels_parent := bus_model.find_child("Wheels", true, false)

	if not is_instance_valid(wheels_parent):
		print("ERROR: No se encontró el nodo Wheels.")
		_set_bus_shadows(bus_model)
		return

	var wheels_mesh_node := wheels_parent.find_child("Wheels_0", true, false)

	if not is_instance_valid(wheels_mesh_node):
		print("ERROR: No se encontró Wheels_0.")
		_set_bus_shadows(bus_model)
		return

	if not wheels_mesh_node is MeshInstance3D:
		print("ERROR: Wheels_0 no es MeshInstance3D.")
		_set_bus_shadows(bus_model)
		return

	print("Separando las cuatro ruedas de Wheels_0...")

	_split_wheels_mesh(
		wheels_mesh_node as MeshInstance3D,
		wheels_parent
	)

	_set_bus_shadows(bus_model)

func _split_wheels_mesh(
	source_node: MeshInstance3D,
	parent: Node3D
) -> void:

	var source_mesh := source_node.mesh as ArrayMesh
	if source_mesh == null:
		print("ERROR: Wheels_0 no contiene un ArrayMesh.")
		return

	var original_transform := source_node.transform

	# -------------------------------------------------
	# Paso 1: recolectar todas las islas (piezas sueltas:
	# neumáticos, llantas, tapacubos, tuercas...) de todas
	# las superficies, guardando su propio centroide y sus
	# caras, sin agruparlas todavía.
	# -------------------------------------------------

	var island_data: Array = []  # cada item: {center, faces, mdt, material}

	for surface_index in range(source_mesh.get_surface_count()):
		var mdt := MeshDataTool.new()
		if mdt.create_from_surface(source_mesh, surface_index) != OK:
			continue

		var material := source_mesh.surface_get_material(surface_index)

		var vertex_faces: Dictionary = {}
		for face_index in range(mdt.get_face_count()):
			for corner in range(3):
				var vi: int = mdt.get_face_vertex(face_index, corner)
				if not vertex_faces.has(vi):
					vertex_faces[vi] = []
				vertex_faces[vi].append(face_index)

		var visited_faces: Dictionary = {}

		for start_face in range(mdt.get_face_count()):
			if visited_faces.has(start_face):
				continue

			var island_faces: Array[int] = []
			var stack: Array[int] = [start_face]
			visited_faces[start_face] = true

			while not stack.is_empty():
				var f: int = stack.pop_back()
				island_faces.append(f)
				for corner in range(3):
					var vi2: int = mdt.get_face_vertex(f, corner)
					var neighbor_list: Array = vertex_faces[vi2]
					for neighbor_face: int in neighbor_list:
						if not visited_faces.has(neighbor_face):
							visited_faces[neighbor_face] = true
							stack.append(neighbor_face)

			var used_vertices: Dictionary = {}
			var sum := Vector3.ZERO
			var count := 0
			for f2: int in island_faces:
				for corner in range(3):
					var vi3: int = mdt.get_face_vertex(f2, corner)
					if not used_vertices.has(vi3):
						used_vertices[vi3] = true
						sum += mdt.get_vertex(vi3)
						count += 1

			if count == 0:
				continue

			island_data.append({
				"center": sum / float(count),
				"faces": island_faces,
				"mdt": mdt,
				"material": material
			})

	print("Piezas sueltas encontradas: ", island_data.size())

	# -------------------------------------------------
	# Paso 2: agrupar las piezas en RUEDAS REALES por
	# cercanía de sus centros. Todas las tuercas, la llanta
	# y el tapacubos de una misma rueda quedan muy cerca
	# entre sí; ruedas distintas quedan mucho más lejos.
	# -------------------------------------------------

	var cluster_threshold: float = 0.4
	var clusters: Array = []  # cada item: {center, indices: Array[int]}

	for i in range(island_data.size()):
		var c: Vector3 = island_data[i].center
		var found := -1
		for ci in range(clusters.size()):
			var cluster_center: Vector3 = clusters[ci].center
			if cluster_center.distance_to(c) < cluster_threshold:
				found = ci
				break
		if found == -1:
			clusters.append({"center": c, "indices": [i]})
		else:
			var idx_array: Array = clusters[found].indices
			idx_array.append(i)

	print("Ruedas reales detectadas (clusters): ", clusters.size())

	# -------------------------------------------------
	# Paso 3: por cada rueda real, usamos como eje el
	# centro de la pieza con mayor radio (el neumático,
	# que por ser circular simétrico tiene su centroide
	# justo en el eje real). Todas las demás piezas del
	# cluster se reconstruyen offseteadas respecto a ESE
	# mismo centro, y quedan como hijas del mismo pivote.
	# -------------------------------------------------

	for cluster in clusters:
		var indices: Array = cluster.indices
		var main_idx: int = -1
		var max_radius: float = -1.0

		for idx: int in indices:
			var isl: Dictionary = island_data[idx]
			var r: float = _island_radius(isl)
			if r > max_radius:
				max_radius = r
				main_idx = idx

		var hub_center: Vector3 = island_data[main_idx].center
		var wheel_index: int = bus_wheels.size()

		var pivot := Node3D.new()
		pivot.name = "WheelPivot_%d" % wheel_index
		parent.add_child(pivot)
		pivot.transform = original_transform
		pivot.position += hub_center
		pivot.set_meta("rotation_axis", Vector3.UP)

		for idx: int in indices:
			var isl: Dictionary = island_data[idx]
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			if isl.material != null:
				st.set_material(isl.material)

			var isl_mdt: MeshDataTool = isl.mdt
			var isl_faces: Array = isl.faces

			for f: int in isl_faces:
				for corner in range(3):
					var vi4: int = isl_mdt.get_face_vertex(f, corner)
					_add_meshdata_triangle_vertex(st, isl_mdt, vi4, hub_center)

			var generated := st.commit()
			if generated == null:
				continue

			var part_mesh := ArrayMesh.new()
			for gs in range(generated.get_surface_count()):
				var arrays := generated.surface_get_arrays(gs)
				part_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
				var gm := generated.surface_get_material(gs)
				if gm != null:
					part_mesh.surface_set_material(part_mesh.get_surface_count() - 1, gm)

			var part_visual := MeshInstance3D.new()
			part_visual.mesh = part_mesh
			part_visual.position = Vector3.ZERO
			pivot.add_child(part_visual)

		bus_wheels.append(pivot)
		bus_wheel_radii.append(maxf(max_radius, 0.05))

		print("Rueda real ", wheel_index, " hub: ", hub_center, " radio: ", max_radius, " piezas: ", indices.size())

	source_node.visible = false
	print("RUEDAS REALES CREADAS: ", bus_wheels.size())


func _island_radius(isl: Dictionary) -> float:
	var r: float = 0.0
	var seen: Dictionary = {}
	var mdt: MeshDataTool = isl.mdt
	var center: Vector3 = isl.center
	var faces: Array = isl.faces

	for f: int in faces:
		for corner in range(3):
			var vi: int = mdt.get_face_vertex(f, corner)
			if seen.has(vi):
				continue
			seen[vi] = true
			var p: Vector3 = mdt.get_vertex(vi)
			var d: float = Vector2(p.x - center.x, p.z - center.z).length()
			if d > r:
				r = d

	return r


func _closest_center_index(p: Vector3, centers: Array[Vector3]) -> int:
	var closest_distance := INF
	var closest_index := -1
	for i in range(centers.size()):
		var dx := p.x - centers[i].x
		var dz := p.z - centers[i].z
		var d := dx * dx + dz * dz
		if d < closest_distance:
			closest_distance = d
			closest_index = i
	return closest_index
func _print_node_tree(node: Node, indent: String = "") -> void:
	print(indent, node.name, " [", node.get_class(), "]")

	for child in node.get_children():
		_print_node_tree(child, indent + "  ")
		
		
func _set_bus_shadows(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	for child in node.get_children():
		if child is Node:
			_set_bus_shadows(child)
	
func _build_player() -> void:
	player = CharacterBody3D.new()
	player.set_script(load("res://scripts/Player.gd"))
	player.position = Vector3(0, 0.1, -0.9)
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
 
func _build_interact_prompt(layer: CanvasLayer) -> void:
	# Indicador "E · interactuar" abajo a la derecha.
	# Se comparte entre banco y botas para que ambas interacciones tengan
	# exactamente el mismo aspecto y la misma tecla.
	interact_prompt = Control.new()
	interact_prompt.name = "InteractPrompt"
	interact_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	interact_prompt.anchor_left = 1.0
	interact_prompt.anchor_right = 1.0
	interact_prompt.anchor_top = 1.0
	interact_prompt.anchor_bottom = 1.0
	interact_prompt.offset_left = -190.0
	interact_prompt.offset_right = -30.0
	interact_prompt.offset_top = -80.0
	interact_prompt.offset_bottom = -30.0
	interact_prompt.visible = false

	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	hbox.alignment = BoxContainer.ALIGNMENT_END
	hbox.add_theme_constant_override("separation", 10)
	interact_prompt.add_child(hbox)

	var text_label := Label.new()
	text_label.text = "Interactuar"
	text_label.add_theme_font_size_override("font_size", 18)
	text_label.modulate = Color(1, 1, 1, 0.9)
	text_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hbox.add_child(text_label)

	# "Tecla" estilo keycap de teclado: panel oscuro redondeado con borde
	# claro y la letra E centrada, igual de legible que un icono en PNG.
	var key_panel := PanelContainer.new()
	key_panel.custom_minimum_size = Vector2(42, 42)
	var key_style := StyleBoxFlat.new()
	key_style.bg_color = Color(0.07, 0.07, 0.08, 0.88)
	key_style.border_color = Color(1, 1, 1, 0.9)
	key_style.set_border_width_all(2)
	key_style.set_corner_radius_all(8)
	key_style.content_margin_left = 4
	key_style.content_margin_right = 4
	key_style.content_margin_top = 4
	key_style.content_margin_bottom = 4
	key_panel.add_theme_stylebox_override("panel", key_style)
	hbox.add_child(key_panel)

	var key_label := Label.new()
	key_label.text = "E"
	key_label.add_theme_font_size_override("font_size", 22)
	key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	key_label.modulate = Color(1, 1, 1, 1)
	key_panel.add_child(key_label)

	layer.add_child(interact_prompt)

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	# No hay textos narrativos en pantalla.
	message_label = Label.new()
	message_label.visible = false
	layer.add_child(message_label)

	_build_interact_prompt(layer)
 
	fade_rect = ColorRect.new()
	fade_rect.color = Color(0.92, 0.94, 0.93, 0.0)
	fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(fade_rect)
 
func _make_material(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	return mat
 
func _make_foliage_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.96
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
 
func _add_static_box(size: Vector3, pos: Vector3, color: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	add_child(body)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.add_child(collision)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 1.0
	mesh.material_override = mat
	body.add_child(mesh)
	return body

func _add_meshdata_triangle_vertex(
	st: SurfaceTool,
	mdt: MeshDataTool,
	vertex_index: int,
	center: Vector3
) -> void:

	var position := mdt.get_vertex(vertex_index)
	var normal := mdt.get_vertex_normal(vertex_index)
	var uv := mdt.get_vertex_uv(vertex_index)
	var color := mdt.get_vertex_color(vertex_index)
	var tangent := mdt.get_vertex_tangent(vertex_index)

	st.set_normal(normal)
	st.set_uv(uv)
	st.set_color(color)
	st.set_tangent(tangent)

	st.add_vertex(position - center)

var tree_template_meshes: Array[ArrayMesh] = []

func _build_tree_templates() -> void:
	tree_template_meshes.clear()
	for scene in tree_scenes:
		var instance := scene.instantiate()
		var aabb: AABB = _get_combined_aabb(instance)
		var raw_height: float = max(aabb.size.y, 0.001)
		var normalize_scale: float = 11.5 / raw_height  # misma altura base que ya usabas
		var base_center: Vector3 = Vector3(
			aabb.position.x + aabb.size.x * 0.5,
			aabb.position.y,
			aabb.position.z + aabb.size.z * 0.5
		) * normalize_scale

		var st_by_material: Dictionary = {}
		_collect_mesh_surfaces(instance, Transform3D.IDENTITY, normalize_scale, base_center, st_by_material)

		var combined := ArrayMesh.new()
		for material in st_by_material.keys():
			var st: SurfaceTool = st_by_material[material]
			st.index()
			var arr_mesh: ArrayMesh = st.commit()
			for s in range(arr_mesh.get_surface_count()):
				var idx: int = combined.get_surface_count()
				combined.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr_mesh.surface_get_arrays(s))
				if material != null:
					combined.surface_set_material(idx, material)

		tree_template_meshes.append(combined)
		instance.queue_free()

func _collect_mesh_surfaces(node: Node3D, parent_transform: Transform3D, extra_scale: float, offset: Vector3, st_by_material: Dictionary) -> void:
	var accumulated: Transform3D = parent_transform * node.transform

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var mesh: Mesh = mi.mesh
		if mesh:
			for s in range(mesh.get_surface_count()):
				var material = mi.get_active_material(s)
				if not st_by_material.has(material):
					var new_st := SurfaceTool.new()
					new_st.begin(Mesh.PRIMITIVE_TRIANGLES)
					st_by_material[material] = new_st
				var st: SurfaceTool = st_by_material[material]

				var mdt := MeshDataTool.new()
				if mdt.create_from_surface(mesh, s) == OK:
					for f in range(mdt.get_face_count()):
						for corner in range(3):
							var vi: int = mdt.get_face_vertex(f, corner)
							var pos: Vector3 = accumulated * mdt.get_vertex(vi) * extra_scale - offset
							var normal: Vector3 = (accumulated.basis * mdt.get_vertex_normal(vi)).normalized()
							st.set_normal(normal)
							st.set_uv(mdt.get_vertex_uv(vi))
							st.add_vertex(pos)

	for child in node.get_children():
		if child is Node3D:
			_collect_mesh_surfaces(child, accumulated, extra_scale, offset, st_by_material)

var _bg_tree_transforms: Array[Array] = []  # una lista por especie

func _queue_bg_tree(pos: Vector3, scale_factor: float, rng: RandomNumberGenerator) -> void:
	_tree_positions.append(pos)

	var species_idx: int = rng.randi_range(0, tree_scenes.size() - 1)
	var bury_depth: float = rng.randf_range(0.32, 0.55) * scale_factor
	var y_rot: float = rng.randf_range(-PI, PI)

	var t := Transform3D()
	t = t.rotated(Vector3.UP, y_rot)
	t.basis = t.basis.scaled(Vector3.ONE * scale_factor)
	t.origin = pos + Vector3(0.0, -bury_depth, 0.0)

	_bg_tree_transforms[species_idx].append(t)

	# Colisión ligera (no cuesta nada en GPU, solo CPU/física).
	var body := StaticBody3D.new()
	body.position = t.origin
	body.rotation.y = y_rot
	add_child(body)
	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.5 * scale_factor
	shape.height = 6.0 * scale_factor
	col.shape = shape
	col.position.y = shape.height * 0.5
	body.add_child(col)

func _finalize_bg_tree_multimeshes(max_visible_distance: float = 90.0) -> void:
	for species_idx in range(tree_billboard_materials.size()):
		var transforms: Array = _bg_tree_transforms[species_idx]
		if transforms.is_empty():
			continue

		var quad := QuadMesh.new()
		var size: Vector2 = tree_billboard_sizes[species_idx]
		quad.size = size
		quad.material = tree_billboard_materials[species_idx]

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = quad
		mm.instance_count = transforms.size()

		for i in range(transforms.size()):
			var t: Transform3D = transforms[i]
			t.origin.y += size.y * 0.5  # centra el quad sobre el punto de anclaje
			t.basis = Basis().scaled(t.basis.get_scale())  # el billboard rota solo, ignora la Y aleatoria
			mm.set_instance_transform(i, t)

		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = max_visible_distance
		add_child(mmi)

func _add_box_to(parent: Node3D, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.95
	node.material_override = mat
	parent.add_child(node)
	return node
var tree_billboard_materials: Array[StandardMaterial3D] = []
var tree_billboard_sizes: Array[Vector2] = []

func _build_tree_billboards() -> void:
	tree_billboard_materials.clear()
	tree_billboard_sizes.clear()

	for species_idx in range(tree_template_meshes.size()):
		var mesh: ArrayMesh = tree_template_meshes[species_idx]
		var tex: Texture2D = await _bake_tree_impostor(mesh, 256)

		var aabb: AABB = mesh.get_aabb()
		var width: float = max(aabb.size.x, aabb.size.z) * 1.15
		var height: float = aabb.size.y

		var mat := StandardMaterial3D.new()
		mat.albedo_texture = tex
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.billboard_keep_scale = true
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.5
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.roughness = 1.0

		tree_billboard_materials.append(mat)
		tree_billboard_sizes.append(Vector2(width, height))


func _bake_tree_impostor(mesh: ArrayMesh, resolution: int) -> Texture2D:
	var aabb: AABB = mesh.get_aabb()
	var center: Vector3 = aabb.position + aabb.size * 0.5
	var largest_dim: float = max(aabb.size.x, max(aabb.size.y, aabb.size.z))

	var sub_viewport := SubViewport.new()
	sub_viewport.size = Vector2i(resolution, resolution)
	sub_viewport.transparent_bg = true
	sub_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(sub_viewport)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	sub_viewport.add_child(mesh_instance)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = largest_dim * 1.15
	cam.position = center + Vector3(0.0, 0.0, largest_dim * 2.0)
	# look_at() necesita estar ya dentro del árbol (usa global_transform).
	# look_at_from_position() no depende de eso, así que evitamos el error
	# "Node not inside tree" que se repetía por cada árbol generado.
	cam.look_at_from_position(cam.position, center, Vector3.UP)
	sub_viewport.add_child(cam)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40, -30, 0)
	light.light_energy = 1.1
	sub_viewport.add_child(light)

	# Esperamos dos frames para asegurar que el viewport ya ha renderizado.
	await get_tree().process_frame
	await get_tree().process_frame

	var img: Image = sub_viewport.get_texture().get_image()
	var tex := ImageTexture.create_from_image(img)

	sub_viewport.queue_free()
	return tex
func _build_ambient_audio() -> void:
	forest_ambient = AudioStreamPlayer.new()
	var stream: AudioStream = load("res://assets/audio/soft.ogg")
	forest_ambient.stream = stream
	forest_ambient.volume_db = -8.0   # ajusta a tu gusto
	forest_ambient.autoplay = true
	forest_ambient.bus = "Master"     # o crea un bus "Ambient" en el mixer
	add_child(forest_ambient)

	# Si el stream no tiene loop activado desde el importador,
	# lo forzamos aquí (funciona con OggVorbis y WAV):
	if stream is AudioStreamOggVorbis:
		stream.loop = true
		
func _count_triangles(node: Node, total: int) -> int:
	if node is MeshInstance3D:
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh:
			for s in range(mesh.get_surface_count()):
				var arrays := mesh.surface_get_arrays(s)
				var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				if indices.size() > 0:
					total += indices.size() / 3
				else:
					var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
					total += verts.size() / 3
	for child in node.get_children():
		total = _count_triangles(child, total)
	return total
