extends CanvasLayer

var label: Label

func _ready() -> void:
    label = Label.new()
    label.position = Vector2(34, 26)
    label.add_theme_font_size_override("font_size", 22)
    label.modulate = Color(1, 1, 1, 0.82)
    add_child(label)

func show_message(text: String, seconds: float = 2.5) -> void:
    label.text = text
    var timer := get_tree().create_timer(seconds)
    timer.timeout.connect(func():
        if is_instance_valid(label):
            label.text = ""
    )
