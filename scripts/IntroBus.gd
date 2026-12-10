extends Node3D

var elapsed := 0.0
var switched := false
var bus: Node3D
var camera: Camera3D

func _ready() -> void:
    _build_scene()
    Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _process(delta: float) -> void:
    elapsed += delta
    if switched:
        return
    # Un poco de traqueteo para dar sensación de viaje.
    if camera:
        camera.position.y = 1.62 + sin(elapsed * 7.0) * 0.012
        camera.position.x = 0.0 + sin(elapsed * 3.1) * 0.006
    if elapsed >= 7.0:
        switched = true
        GameState.change_scene_with_fade("res://scenes/BusStop.tscn")

func _build_scene() -> void:
    var env := WorldEnvironment.new()
    env.environment = Environment.new()
    env.environment.background_mode = Environment.BG_COLOR
    env.environment.background_color = Color("#12202b")
    env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.environment.ambient_light_color = Color("#8ca2b0")
    env.environment.ambient_light_energy = 0.42
    add_child(env)

    var light := OmniLight3D.new()
    light.position = Vector3(0, 2.4, 0)
    light.light_color = Color("#ffd6a1")
    light.light_energy = 1.8
    light.omni_range = 10.0
    add_child(light)

    # Interior simple del autobús.
    _add_box(Vector3(4.4, 0.22, 12.0), Vector3(0, -1.15, 0), Color("#25282b"))
    _add_box(Vector3(4.4, 2.3, 0.18), Vector3(0, 1.1, -5.8), Color("#1d2022"))
    _add_box(Vector3(0.18, 2.4, 12.0), Vector3(-2.1, 0.0, 0), Color("#202326"))
    _add_box(Vector3(0.18, 2.4, 12.0), Vector3(2.1, 0.0, 0), Color("#202326"))

    # Ventanas con un exterior oscuro azulado.
    _add_box(Vector3(0.08, 1.35, 10.5), Vector3(-2.0, 0.35, 0), Color("#203642"))
    _add_box(Vector3(0.08, 1.35, 10.5), Vector3(2.0, 0.35, 0), Color("#203642"))

    # Asientos vistos desde la primera persona.
    for z in [-3.8, -1.5, 0.8, 3.1]:
        _add_box(Vector3(1.35, 1.0, 0.95), Vector3(-0.82, -0.35, z), Color("#5b4b42"))
        _add_box(Vector3(1.35, 1.35, 0.3), Vector3(-0.82, 0.35, z + 0.28), Color("#644f45"))
        _add_box(Vector3(1.35, 1.0, 0.95), Vector3(0.82, -0.35, z), Color("#5b4b42"))
        _add_box(Vector3(1.35, 1.35, 0.3), Vector3(0.82, 0.35, z + 0.28), Color("#644f45"))

    camera = Camera3D.new()
    camera.name = "Camera3D"
    camera.position = Vector3(0, 1.62, 4.0)
    camera.rotation.y = PI
    camera.current = true
    add_child(camera)

    var hud := HUDBus
    hud.show_message("", 0.1)
    hud.show_message("Última parada", 2.2)

func _add_box(size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
    var mesh := BoxMesh.new()
    mesh.size = size
    var node := MeshInstance3D.new()
    node.mesh = mesh
    node.position = pos
    var mat := StandardMaterial3D.new()
    mat.albedo_color = color
    mat.roughness = 0.95
    node.material_override = mat
    add_child(node)
    return node
