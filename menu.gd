# Floating button panel. Point with the right hand and pull the trigger.
extends Node3D

const W := 0.9
const H := 0.085
var buttons: Array = []  # [center_y, callable]

func show_rows(rows: Array) -> void:
	for n in get_children():
		n.queue_free()
	buttons.clear()
	var y := (rows.size() - 1) * (H + 0.01) / 2.0
	for row in rows:
		var mi := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(W, H)
		mi.mesh = quad
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color("c2187a") if row[1].is_valid() else Color("222222")
		mi.material_override = m
		mi.position.y = y
		add_child(mi)
		var label := Label3D.new()
		label.text = row[0]
		label.font_size = 40
		label.pixel_size = 0.001
		label.position = Vector3(0, y, 0.005)
		add_child(label)
		buttons.append([y, row[1]])
		y -= H + 0.01

func click(from: Vector3, dir: Vector3) -> void:
	var o := to_local(from)
	var d := global_transform.basis.inverse() * dir
	if absf(d.z) < 0.001:
		return
	var t := -o.z / d.z
	if t < 0:
		return
	var hit := o + d * t
	for b in buttons:
		if absf(hit.x) < W / 2.0 and absf(hit.y - b[0]) < H / 2.0 and b[1].is_valid():
			b[1].call()
			return
