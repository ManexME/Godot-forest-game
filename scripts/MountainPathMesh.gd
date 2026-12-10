@tool
## MountainPathMesh
## -----------------
## Genera automáticamente una malla de "sendero de tierra" (una cinta plana
## con los bordes irregulares) que sigue la curva de este Path3D.
##
## Cómo usarlo:
## 1. Este nodo YA trae una curva inicial (default_points) para que veas
##    resultado desde el primer momento.
## 2. Si quieres redibujar el camino a mano, selecciona el nodo en el
##    viewport 3D y arrastra los puntos de la curva como con cualquier
##    Path3D normal (Godot te deja añadir/mover/borrar puntos con el mouse).
##    La malla se regenera sola en cuanto sueltas el punto.
## 3. Juega con "width", "edge_noise_amount" y "edge_noise_scale" en el
##    Inspector para darle más o menos aspecto de sendero desgastado.
extends Path3D
class_name MountainPathMesh

## Puntos usados SOLO la primera vez (si la curva está vacía) para que el
## camino no nazca recto. Edítalos aquí o, mejor, arrastra los puntos en
## el editor 3D una vez creado el nodo.
@export var default_points: PackedVector3Array = PackedVector3Array()

@export_range(0.5, 8.0, 0.1) var width: float = 2.2:
	set(value):
		width = value
		_rebuild()

## Cuánto varía el ancho del sendero de un punto a otro (0 = cinta perfecta,
## más alto = bordes muy irregulares, tipo trocha).
@export_range(0.0, 1.5, 0.05) var edge_noise_amount: float = 0.35:
	set(value):
		edge_noise_amount = value
		_rebuild()

## Escala del ruido de los bordes. Valores pequeños = variaciones largas y
## suaves; valores grandes = bordes muy "mordidos" y frecuentes.
@export_range(0.01, 1.0, 0.01) var edge_noise_scale: float = 0.12:
	set(value):
		edge_noise_scale = value
		_rebuild()

## Distancia entre muestras al "hornear" la curva. Más bajo = curva más
## suave pero más triángulos.
@export_range(0.1, 2.0, 0.05) var bake_interval: float = 0.4:
	set(value):
		bake_interval = value
		_rebuild()

@export var path_material: Material:
	set(value):
		path_material = value
		if _mesh_instance:
			_mesh_instance.set_surface_override_material(0, path_material)

var _mesh_instance: MeshInstance3D
var _noise := FastNoiseLite.new()


func _ready() -> void:
	_noise.seed = 4242
	_noise.frequency = 1.0
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN

	if curve == null:
		curve = Curve3D.new()

	if curve.point_count == 0 and default_points.size() > 0:
		for p in default_points:
			curve.add_point(p)

	if not curve.changed.is_connected(_rebuild):
		curve.changed.connect(_rebuild)

	_rebuild()


func _rebuild() -> void:
	if curve == null or curve.point_count < 2:
		return

	curve.bake_interval = bake_interval
	var points := curve.get_baked_points()
	if points.size() < 2:
		return

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)

	var dist := 0.0
	for i in points.size():
		var p: Vector3 = points[i]
		var forward: Vector3
		if i == 0:
			forward = (points[i + 1] - p).normalized()
		elif i == points.size() - 1:
			forward = (p - points[i - 1]).normalized()
		else:
			forward = (points[i + 1] - points[i - 1]).normalized()

		var right := forward.cross(Vector3.UP)
		if right.length() < 0.001:
			right = Vector3.RIGHT
		right = right.normalized()

		if i > 0:
			dist += p.distance_to(points[i - 1])

		var n := _noise.get_noise_1d(dist / max(edge_noise_scale, 0.001))
		var jitter := 1.0 + n * edge_noise_amount
		var half_w : float= max(width * jitter, 0.2) * 0.5

		var v_left := p - right * half_w
		var v_right := p + right * half_w
		var v : float= dist / max(width, 0.01)

		st.set_uv(Vector2(0.0, v))
		st.add_vertex(v_left)
		st.set_uv(Vector2(1.0, v))
		st.add_vertex(v_right)

	st.generate_normals()
	var mesh := st.commit()

	if not is_instance_valid(_mesh_instance):
		_mesh_instance = get_node_or_null("PathMesh")
	if not is_instance_valid(_mesh_instance):
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "PathMesh"
		add_child(_mesh_instance)
		if Engine.is_editor_hint() and get_tree() and get_tree().edited_scene_root:
			_mesh_instance.owner = get_tree().edited_scene_root

	_mesh_instance.mesh = mesh
	if path_material:
		_mesh_instance.set_surface_override_material(0, path_material)
