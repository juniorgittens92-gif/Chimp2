# Builds the maps. Every solid is a box, so hands can climb anything.
extends Node3D

var boxes: Array[AABB] = []
var items: Array = []  # [position, is_gem]
var spawn := Vector3(0, 0.2, 8)
var mats := {}

func mat(c: Color) -> StandardMaterial3D:
	if not mats.has(c):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 1.0
		mats[c] = m
	return mats[c]

func box(pos: Vector3, size: Vector3, c: Color, solid := true) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat(c)
	mi.position = pos
	add_child(mi)
	if solid:
		boxes.append(AABB(pos - size / 2.0, size))

func tree(x: float, z: float, h: float) -> void:
	box(Vector3(x, h / 2.0, z), Vector3(0.7, h, 0.7), Color("6b4428"))
	box(Vector3(x, h + 0.6, z), Vector3(3.4, 1.2, 3.4), Color("3f9b32"))
	box(Vector3(x, h + 1.6, z), Vector3(2.0, 0.9, 2.0), Color("5cbb3c"))
	box(Vector3(x + 1.3, h - 1.6, z), Vector3(0.12, 3.2, 0.12), Color("2f7d2a"))  # vine

func build(map: String) -> void:
	for n in get_children():
		n.queue_free()
	boxes.clear()
	items.clear()
	var lava := map == "volcano"
	var grass := Color("4a4448") if lava else Color("5aa83a")
	var rock := Color("77736c")
	var wood := Color("9a6a3a")
	# Ground with a hole (x 8..12, z -12..-8) leading underground
	box(Vector3(-11, -0.5, 0), Vector3(38, 1, 60), grass)
	box(Vector3(21, -0.5, 0), Vector3(18, 1, 60), grass)
	box(Vector3(10, -0.5, -21), Vector3(4, 1, 18), grass)
	box(Vector3(10, -0.5, 11), Vector3(4, 1, 38), grass)
	box(Vector3(0, -15, 0), Vector3(200, 0.5, 200), Color("ff6a10") if lava else Color("1fa5c4"), false)
	# Secret underground monkey city
	box(Vector3(10, -10.5, -10), Vector3(24, 1, 24), Color("5b5048"))
	for s in [-1, 1]:
		box(Vector3(10 + s * 12.5, -5.5, -10), Vector3(1, 9, 24), rock)
		box(Vector3(10, -5.5, -10 + s * 12.5), Vector3(24, 9, 1), rock)
	box(Vector3(8.3, -5, -10), Vector3(0.3, 10, 0.3), Color("2f7d2a"))  # way in and out
	for p in [Vector3(3, -8.5, -17), Vector3(17, -8.5, -17), Vector3(3, -8.5, -3), Vector3(17, -8.5, -3)]:
		box(p, Vector3(4, 3, 4), wood)
		box(p + Vector3(0, 2.0, 0), Vector3(5, 0.6, 5), Color("d8b23c"))
		items.append([p + Vector3(0, 2.8, 0), false])
	items.append([Vector3(20, -9, -19), true])
	# Cave and hidden tunnel
	for s in [-1, 1]:
		box(Vector3(-14 + s * 2.5, 1.5, -10), Vector3(1.5, 3, 14), rock)
	box(Vector3(-14, 3.5, -10), Vector3(6.5, 1, 14), rock)
	box(Vector3(-14, 1.5, -18), Vector3(6.5, 3, 1), rock)
	box(Vector3(-12.6, 0.9, -15), Vector3(1.4, 1.8, 0.4), rock)
	items.append([Vector3(-13, 0.6, -16.5), true])
	items.append([Vector3(-14, 0.8, -8), false])
	# Treehouse, ruins, bridge
	box(Vector3(0, 4, -12), Vector3(7, 0.4, 6), wood)
	box(Vector3(0, 7, -12), Vector3(8, 0.4, 7), wood)
	for sx in [-3, 3]:
		for sz in [-14.5, -9.5]:
			box(Vector3(sx, 3.5, sz), Vector3(0.35, 7, 0.35), wood)
	box(Vector3(8, 4, -2), Vector3(0.4, 8, 0.4), wood)
	box(Vector3(4.5, 4, -7), Vector3(2, 0.3, 8), wood)
	for i in range(8):
		box(Vector3(14 + i * 0.9, 0.3 + i * 0.6, 4), Vector3(0.9, 0.6 + i * 1.2, 3), rock)
	items.append([Vector3(0, 8, -12), true])
	items.append([Vector3(0, 4.8, -12), false])
	items.append([Vector3(20.3, 10.5, 4), false])
	for i in range(14):
		var a := i * TAU / 14.0
		var p := Vector3(cos(a) * 22.0, 0, sin(a) * 22.0)
		if lava:
			box(p + Vector3(0, 3, 0), Vector3(2.5, 6 + i % 3 * 2, 2.5), Color("39333a"))
		else:
			tree(p.x, p.z, 5.0 + i % 3 * 1.5)
		if i % 2 == 0:
			items.append([p * 0.8 + Vector3(0, 0.8, 0), false])
	if lava:
		box(Vector3(0, 0.02, -2), Vector3(6, 0.05, 4), Color("ff6a10"), false)
		box(Vector3(-6, 3, 6), Vector3(4, 6, 4), Color("39333a"))
		box(Vector3(-6, 6.05, 6), Vector3(2, 0.1, 2), Color("ff6a10"), false)
	else:
		for p in [Vector2(-7, 2), Vector2(6, 9), Vector2(-4, 14)]:
			tree(p.x, p.y, 6.0)
	# Staff room, high in the sky
	box(Vector3(0, 39.5, 0), Vector3(8, 1, 8), Color("4b2a7a"))
	for s in [-1, 1]:
		box(Vector3(s * 4, 42, 0), Vector3(0.4, 4, 8), Color("7a4fc0"))
		box(Vector3(0, 42, s * 4), Vector3(8, 4, 0.4), Color("7a4fc0"))
	var sign_label := Label3D.new()
	sign_label.text = "STAFF ROOM"
	sign_label.font_size = 96
	sign_label.position = Vector3(0, 42.5, -3.7)
	add_child(sign_label)

# Returns where a sphere should be after pushing it out of every box.
func push_out(p: Vector3, r: float) -> Vector3:
	for b in boxes:
		var c := p.clamp(b.position, b.end)
		var d := p - c
		if d.length_squared() >= r * r:
			continue
		if d.length_squared() > 0.000001:
			p = c + d.normalized() * r
		else:
			var best := INF
			var out := p
			for axis in 3:
				for side in [b.position[axis] - r, b.end[axis] + r]:
					if absf(side - p[axis]) < best:
						best = absf(side - p[axis])
						out = p
						out[axis] = side
			p = out
	return p
