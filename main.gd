extends Node3D

const PORT := 7777
const MAX_PLAYERS := 10
const World := preload("res://world.gd")
const Menu := preload("res://menu.gd")
const SHOP := {
	"Party hat": [20, "hat", Color("ff3ea5")], "Crown": [100, "hat", Color("ffd21f")],
	"Gold fur": [60, "skin", Color("c99a2e")], "Blue fur": [30, "skin", Color("2f5d9e")],
	"Red scarf": [15, "acc", Color("d63031")],
}

var world: Node3D
var menu: Node3D
var origin: XROrigin3D
var camera: XRCamera3D
var hands: Array[XRController3D] = []
var anchors: Array = [null, null]
var normals: Array = [Vector3.UP, Vector3.UP]
var velocity := Vector3.ZERO
var hud: Label3D
var aim: XRController3D
var pointer: MeshInstance3D
var page := "main"
var selected := 0
var join_ip := "192.168."
var held := {}
var send_timer := 0.0

# Shared game state (the host is the only one who changes it)
var players := {}  # id -> {name, role, muted, staff, it, bananas, owned, wear}
var taken := {}    # item index -> true
var map_name := "jungle"
var mode := "free"
var round_time := 0.0
# Host only
var uids := {}
var save := {"bans": {}, "wallets": {}, "mods": {}}
# This headset
var avatars := {}
var item_nodes: Array = []
var my_uid := ""
var my_name := ""

func _ready() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if xr and xr.is_initialized():
		get_viewport().use_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("87c9ee")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.55
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 35, 0)
	add_child(sun)
	world = World.new()
	add_child(world)
	origin = XROrigin3D.new()
	add_child(origin)
	camera = XRCamera3D.new()
	origin.add_child(camera)
	for side in ["left_hand", "right_hand"]:
		var c := XRController3D.new()
		c.tracker = side
		c.pose = "grip"
		origin.add_child(c)
		cube(c, Vector3.ZERO, Vector3(0.1, 0.08, 0.14), Color("5a3d2b"))
		hands.append(c)
	aim = XRController3D.new()
	aim.tracker = "right_hand"
	aim.pose = "aim"
	origin.add_child(aim)
	pointer = cube(aim, Vector3(0, 0, -0.6), Vector3(0.004, 0.004, 1.2), Color.WHITE)
	hud = Label3D.new()
	hud.pixel_size = 0.001
	hud.font_size = 32
	hud.position = Vector3(0, -0.28, -0.9)
	camera.add_child(hud)
	menu = Menu.new()
	add_child(menu)
	menu.visible = false
	load_identity()
	multiplayer.peer_disconnected.connect(_on_left)
	multiplayer.connected_to_server.connect(func(): hello.rpc_id(1, my_uid, my_name))
	multiplayer.connection_failed.connect(start_host)
	multiplayer.server_disconnected.connect(start_host)
	start_host()

func load_identity() -> void:
	var cfg := ConfigFile.new()
	cfg.load("user://me.cfg")
	my_uid = cfg.get_value("me", "uid", "%08x%08x" % [randi(), randi()])
	my_name = cfg.get_value("me", "name", "Chimp%d" % randi_range(100, 999))
	cfg.set_value("me", "uid", my_uid)
	cfg.set_value("me", "name", my_name)
	cfg.save("user://me.cfg")
	var f := FileAccess.open("user://server.json", FileAccess.READ)
	if f:
		var data = JSON.parse_string(f.get_as_text())
		if data is Dictionary:
			save.merge(data, true)

func address(id: int) -> String:
	var peer: ENetMultiplayerPeer = multiplayer.multiplayer_peer
	return peer.get_peer(id).get_remote_address()

func store() -> void:
	var f := FileAccess.open("user://server.json", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(save))

# ---------- Connecting ----------
func reset_session() -> void:
	players.clear()
	uids.clear()
	taken.clear()
	mode = "free"
	for a in avatars.values():
		a.queue_free()
	avatars.clear()

func start_host() -> void:
	reset_session()
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(PORT, MAX_PLAYERS - 1) == OK:
		multiplayer.multiplayer_peer = peer
	else:
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	add_player(1, my_uid, my_name, "owner")
	set_map("jungle")
	teleport(world.spawn)

func join() -> void:
	multiplayer.multiplayer_peer.close()
	reset_session()
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(join_ip, PORT) != OK:
		start_host()
		return
	multiplayer.multiplayer_peer = peer
	menu.visible = false

func add_player(id: int, uid: String, pname: String, role: String) -> void:
	uids[id] = uid
	var wallet: Dictionary = save.wallets.get(uid, {"bananas": 0, "owned": [], "wear": {}})
	save.wallets[uid] = wallet
	players[id] = {"name": pname.left(14), "role": role, "muted": false, "staff": role == "owner",
		"it": false, "bananas": wallet.bananas, "owned": wallet.owned, "wear": wallet.wear}

@rpc("any_peer", "reliable")
func hello(uid: String, pname: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if players.has(id):
		return
	var ip := address(id)
	if save.bans.has(uid) or uid == my_uid or uid in uids.values() or save.bans.values().any(func(b): return b.ip == ip):
		multiplayer.multiplayer_peer.disconnect_peer(id)
		return
	add_player(id, uid, pname, "mod" if save.mods.has(uid) else "player")
	sync_all()
	tp.rpc_id(id, world.spawn)

func _on_left(id: int) -> void:
	players.erase(id)
	uids.erase(id)
	if avatars.has(id):
		avatars[id].queue_free()
		avatars.erase(id)
	if multiplayer.is_server():
		sync_all()

func sync_all() -> void:
	state.rpc(players, taken, map_name, mode)

@rpc("authority", "call_local", "reliable")
func state(p: Dictionary, t: Dictionary, m: String, md: String) -> void:
	players = p
	mode = md
	if m != map_name:
		set_map(m)
		teleport(world.spawn)
	taken = t
	for i in item_nodes.size():
		item_nodes[i].visible = not taken.has(i)
	for id in avatars.keys():
		if not players.has(id):
			avatars[id].queue_free()
			avatars.erase(id)
	for id in avatars:
		dress(avatars[id], players[id])
	if menu.visible:
		draw_menu()

func set_map(m: String) -> void:
	map_name = m
	world.build(m)
	taken.clear()
	item_nodes.clear()
	for it in world.items:
		var n := cube(world, it[0], Vector3(0.22, 0.22, 0.22) if it[1] else Vector3(0.1, 0.35, 0.1),
			Color("35e0ff") if it[1] else Color("ffe135"))
		n.rotation_degrees = Vector3(0, 45, 30)
		item_nodes.append(n)

# ---------- Chimps ----------
func cube(parent: Node, pos: Vector3, size: Vector3, c: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = world.mat(c)
	mi.position = pos
	parent.add_child(mi)
	return mi

func make_avatar() -> Node3D:
	var a := Node3D.new()
	add_child(a)
	for part in ["Head", "Body", "L", "R"]:
		var n := Node3D.new()
		n.name = part
		a.add_child(n)
	var tag := Label3D.new()
	tag.name = "Tag"
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.font_size = 48
	tag.outline_size = 12
	tag.pixel_size = 0.003
	a.add_child(tag)
	return a

func dress(a: Node3D, p: Dictionary) -> void:
	var tag: Label3D = a.get_node("Tag")
	tag.text = p.name
	tag.modulate = Color.WHITE
	if p.role == "owner":
		tag.text = "[OWNER]\n" + p.name
		tag.modulate = Color("ffd21f")
	elif p.role == "mod":
		tag.text = "[MODERATOR]\n" + p.name
		tag.modulate = Color("4fb4ff")
	var fur := Color("8a5a34")
	if p.wear.has("skin"):
		fur = SHOP[p.wear.skin][2]
	if p.it:
		fur = Color("46d62a")
	for part in ["Head", "Body", "L", "R"]:
		for c in a.get_node(part).get_children():
			c.queue_free()
	var head: Node3D = a.get_node("Head")
	cube(head, Vector3.ZERO, Vector3(0.34, 0.3, 0.3), fur)
	cube(head, Vector3(0, -0.04, -0.16), Vector3(0.24, 0.17, 0.05), Color("f0c9a0"))
	for s in [-1, 1]:
		cube(head, Vector3(s * 0.21, 0.02, 0), Vector3(0.09, 0.14, 0.05), Color("f0c9a0"))
		cube(head, Vector3(s * 0.06, 0.02, -0.19), Vector3(0.05, 0.06, 0.02), Color("1a1008"))
	if p.wear.has("hat"):
		cube(head, Vector3(0, 0.23, 0), Vector3(0.2, 0.16, 0.2), SHOP[p.wear.hat][2])
	var body: Node3D = a.get_node("Body")
	cube(body, Vector3.ZERO, Vector3(0.4, 0.5, 0.26), fur)
	if p.wear.has("acc"):
		cube(body, Vector3(0, 0.23, 0), Vector3(0.44, 0.09, 0.3), SHOP[p.wear.acc][2])
	for part in ["L", "R"]:
		cube(a.get_node(part), Vector3.ZERO, Vector3(0.14, 0.12, 0.18), fur)

@rpc("any_peer", "unreliable_ordered")
func pose(head: Transform3D, l: Transform3D, r: Transform3D) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if players.has(id):
		move_avatar(id, head, l, r)
		for other in players:
			if other != id and other != 1:
				relay.rpc_id(other, id, head, l, r)

@rpc("authority", "unreliable")
func relay(id: int, head: Transform3D, l: Transform3D, r: Transform3D) -> void:
	move_avatar(id, head, l, r)

func move_avatar(id: int, head: Transform3D, l: Transform3D, r: Transform3D) -> void:
	if not players.has(id):
		return
	if not avatars.has(id):
		avatars[id] = make_avatar()
		dress(avatars[id], players[id])
	var a: Node3D = avatars[id]
	a.get_node("Head").global_transform = head
	a.get_node("Body").global_position = head.origin + Vector3(0, -0.4, 0)
	a.get_node("Body").rotation.y = head.basis.get_euler().y
	a.get_node("L").global_transform = l
	a.get_node("R").global_transform = r
	a.get_node("Tag").global_position = head.origin + Vector3(0, 0.55, 0)

# ---------- Movement ----------
func teleport(p: Vector3) -> void:
	origin.global_position += p + Vector3(0, 1.3, 0) - camera.global_position
	velocity = Vector3.ZERO
	anchors = [null, null]

@rpc("authority", "call_local", "reliable")
func tp(p: Vector3) -> void:
	teleport(p)

func pressed(i: int, action: String) -> bool:
	var down := hands[i].get_float(action) > 0.6 if action in ["trigger", "grip"] else hands[i].is_button_pressed(action)
	var key := str(i) + action
	var was: bool = held.get(key, false)
	held[key] = down
	return down and not was

func _physics_process(dt: float) -> void:
	var move := Vector3.ZERO
	var count := 0
	for i in 2:
		var h := hands[i].global_position
		var grip := hands[i].get_float("grip") > 0.6
		if anchors[i] != null:
			var off: Vector3 = h - anchors[i]
			if off.length() > 0.7 or (not grip and off.dot(normals[i]) > 0.04):
				anchors[i] = null
		if anchors[i] == null:
			var out: Vector3 = world.push_out(h, 0.09 if grip else 0.06)
			if out != h:
				anchors[i] = out
				normals[i] = (out - h).normalized()
		if anchors[i] != null:
			move += anchors[i] - h
			count += 1
	if count > 0:
		move /= count
		origin.global_position += move
		velocity = velocity.lerp((move / dt * 1.2).limit_length(9.0), 0.35)
	else:
		velocity.y -= 9.8 * dt
		origin.global_position += velocity * dt
	var body := camera.global_position + Vector3(0, -0.55, 0)
	for point in [camera.global_position, body]:
		var fix: Vector3 = world.push_out(point, 0.22) - point
		if fix != Vector3.ZERO:
			origin.global_position += fix
			velocity = velocity.slide(fix.normalized()) * 0.92
	if camera.global_position.y < -13.0:
		teleport(world.spawn)
	if map_name == "volcano" and absf(body.x) < 3.0 and absf(body.z + 2.0) < 2.0 and body.y < 0.6:
		teleport(world.spawn)

func _process(dt: float) -> void:
	if pressed(0, "ax_button") or pressed(0, "menu_button"):
		menu.visible = not menu.visible
		if menu.visible:
			page = "main"
			var fwd := -camera.global_basis.z
			fwd.y = 0
			menu.global_position = camera.global_position + fwd.normalized() * 1.1
			menu.look_at(camera.global_position, Vector3.UP, true)
			draw_menu()
	pointer.visible = menu.visible
	var click := pressed(1, "trigger")
	if click and menu.visible:
		menu.click(aim.global_position, -aim.global_basis.z)
	if multiplayer.multiplayer_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		hud.text = "Connecting..."
		return
	var me := multiplayer.get_unique_id()
	if not players.has(me):
		return
	hud.text = "Bananas: %d   %s   %s" % [players[me].bananas, mode, "YOU ARE IT!" if players[me].it else ""]
	send_timer += dt
	if send_timer > 0.05:
		send_timer = 0.0
		var t := [camera.global_transform, hands[0].global_transform, hands[1].global_transform]
		if multiplayer.is_server():
			for other in players:
				if other != 1:
					relay.rpc_id(other, 1, t[0], t[1], t[2])
		else:
			pose.rpc_id(1, t[0], t[1], t[2])
		for i in item_nodes.size():
			if not taken.has(i) and camera.global_position.distance_to(item_nodes[i].global_position) < 1.5:
				collect.rpc_id(1, i)
	if multiplayer.is_server():
		referee(dt)

# ---------- Host rules ----------
func sender() -> int:
	var id := multiplayer.get_remote_sender_id()
	return 1 if id == 0 else id

func head_of(id: int) -> Vector3:
	if id == 1:
		return camera.global_position
	return avatars[id].get_node("Head").global_position if avatars.has(id) else Vector3(999, 999, 999)

@rpc("any_peer", "call_local", "reliable")
func collect(i: int) -> void:
	var id := sender()
	if not multiplayer.is_server() or not players.has(id) or taken.has(i) or i < 0 or i >= item_nodes.size():
		return
	if head_of(id).distance_to(item_nodes[i].global_position) > 2.5:
		return
	taken[i] = true
	pay(id, 10 if world.items[i][1] else 1)
	sync_all()
	get_tree().create_timer(45.0).timeout.connect(func():
		taken.erase(i)
		sync_all())

func pay(id: int, amount: int) -> void:
	players[id].bananas += amount
	save.wallets[uids[id]].bananas = players[id].bananas
	store()

@rpc("any_peer", "call_local", "reliable")
func buy(item: String) -> void:
	var id := sender()
	if not multiplayer.is_server() or not players.has(id) or not SHOP.has(item):
		return
	var p: Dictionary = players[id]
	if not p.owned.has(item):
		if p.bananas < SHOP[item][0]:
			return
		pay(id, -SHOP[item][0])
		p.owned.append(item)
	var slot: String = SHOP[item][1]
	if p.wear.get(slot, "") == item:
		p.wear.erase(slot)
	else:
		p.wear[slot] = item
	store()
	sync_all()

func start_mode(m: String) -> void:
	mode = m
	round_time = 180.0
	for p in players.values():
		p.it = false
	if m in ["infection", "hide and seek"]:
		if players.size() < 2:
			mode = "free"
		else:
			var first: int = players.keys().pick_random()
			players[first].it = true
			if m == "hide and seek":
				round_time = 200.0  # first 20 seconds are for hiding
	sync_all()

func referee(dt: float) -> void:
	for id in players:
		var p := head_of(id)
		if not players[id].staff and absf(p.x) < 4.2 and absf(p.z) < 4.2 and p.y > 39.0 and p.y < 46.0:
			tp.rpc_id(id, world.spawn)
	if mode == "free":
		return
	round_time -= dt
	if round_time <= 0.0:
		start_mode("free")
		return
	if mode == "treasure hunt" or (mode == "hide and seek" and round_time > 180.0):
		return
	for a in players:
		if not players[a].it:
			continue
		var reach: Array = [head_of(a)]
		if a == 1:
			reach = [hands[0].global_position, hands[1].global_position]
		elif avatars.has(a):
			reach = [avatars[a].get_node("L").global_position, avatars[a].get_node("R").global_position]
		for b in players:
			if not players[b].it and reach.any(func(h): return h.distance_to(head_of(b) + Vector3(0, -0.25, 0)) < 0.55):
				players[b].it = true
				sync_all()
				return
	if players.values().all(func(p): return p.it):
		start_mode("free")

# Every staff power is checked here, on the host.
@rpc("any_peer", "call_local", "reliable")
func admin(action: String, target) -> void:
	var id := sender()
	if not multiplayer.is_server() or not players.has(id):
		return
	var role: String = players[id].role
	if role == "player" or (role == "mod" and not action in ["mute", "kick", "ban"]):
		return
	match action:
		"map":
			set_map(target)
			sync_all()
			for p in players:
				tp.rpc_id(p, world.spawn)
			return
		"mode":
			start_mode(target)
			return
		"unban":
			save.bans.erase(target)
			store()
			sync_all()
			return
	if not players.has(target) or target == id or players[target].role == "owner":
		return
	if role == "mod" and players[target].role == "mod":
		return
	match action:
		"mute":
			players[target].muted = not players[target].muted
		"kick":
			multiplayer.multiplayer_peer.disconnect_peer(target)
		"ban":
			var ip := address(target)
			save.bans[uids[target]] = {"name": players[target].name, "ip": ip}
			store()
			multiplayer.multiplayer_peer.disconnect_peer(target)
		"mod":
			if players[target].role == "mod":
				players[target].role = "player"
				save.mods.erase(uids[target])
			else:
				players[target].role = "mod"
				save.mods[uids[target]] = true
			store()
		"staff":
			players[target].staff = not players[target].staff
			tp.rpc_id(target, Vector3(0, 40.2, 0) if players[target].staff else world.spawn)
		"bring":
			tp.rpc_id(target, head_of(id) + Vector3(0, 0, -1))
	sync_all()

@rpc("any_peer", "call_local", "reliable")
func say(n: int) -> void:
	var id := sender()
	var lines := ["Hi!", "Follow me!", "Help!", "Good game!"]
	if multiplayer.is_server() and players.has(id) and not players[id].muted and n >= 0 and n < 4:
		bubble.rpc(id, lines[n])

@rpc("authority", "call_local", "reliable")
func bubble(id: int, text: String) -> void:
	if avatars.has(id):
		var tag: Label3D = avatars[id].get_node("Tag")
		tag.text += "\n\"%s\"" % text
		get_tree().create_timer(4.0).timeout.connect(func():
			if avatars.has(id):
				dress(avatars[id], players[id]))

# ---------- Menus ----------
func go(p: String) -> void:
	page = p
	draw_menu.call_deferred()

func pick(id: int) -> void:
	selected = id
	go("player")

func ask(action: String, target) -> void:
	admin.rpc_id(1, action, target)

func type_ip(c: String) -> void:
	if c == "del":
		join_ip = join_ip.left(-1)
	else:
		join_ip += c
	draw_menu.call_deferred()

func draw_menu() -> void:
	var me := multiplayer.get_unique_id()
	if not players.has(me):
		return
	var role: String = players[me].role
	var none := Callable()
	var rows: Array = []
	match page:
		"main":
			rows = [["CHIMP CHAOS", none], ["Shop", go.bind("shop")], ["Quick chat", go.bind("chat")],
				["Join a friend", go.bind("join")], ["Return to spawn", func(): teleport(world.spawn)]]
			if role == "owner":
				var ips := Array(IP.get_local_addresses()).filter(func(a): return a.begins_with("192.") or a.begins_with("10."))
				rows.append(["Your IP: " + (ips[0] if ips else "no Wi-Fi"), none])
				rows.append(["OWNER MENU", go.bind("players")])
				rows.append(["Maps and game modes", go.bind("games")])
				rows.append(["Ban list", go.bind("bans")])
			elif role == "mod":
				rows.append(["MODERATOR PANEL", go.bind("players")])
		"shop":
			for item in SHOP:
				var status := "owned" if players[me].owned.has(item) else "%d bananas" % SHOP[item][0]
				rows.append(["%s (%s)" % [item, status], func(): buy.rpc_id(1, item)])
		"chat":
			var lines := ["Hi!", "Follow me!", "Help!", "Good game!"]
			for n in 4:
				rows.append([lines[n], func(): say.rpc_id(1, n)])
		"join":
			rows = [["Host IP: " + join_ip, none]]
			for c in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", ".", "del"]:
				rows.append([c, type_ip.bind(c)])
			rows.append(["CONNECT", join])
		"players":
			rows = [["Pick a player", none]]
			for id in players:
				if id != me:
					rows.append([players[id].name, pick.bind(id)])
		"player":
			if players.has(selected):
				var t: Dictionary = players[selected]
				rows = [[t.name, none], ["Unmute" if t.muted else "Mute", ask.bind("mute", selected)],
					["Kick", ask.bind("kick", selected)], ["Ban", ask.bind("ban", selected)]]
				if role == "owner":
					rows.append(["Remove moderator" if t.role == "mod" else "Make moderator", ask.bind("mod", selected)])
					rows.append(["Remove from staff room" if t.staff else "Send to staff room", ask.bind("staff", selected)])
					rows.append(["Bring to me", ask.bind("bring", selected)])
		"games":
			rows = [["Map: jungle", ask.bind("map", "jungle")], ["Map: volcano", ask.bind("map", "volcano")]]
			for m in ["free", "infection", "hide and seek", "treasure hunt"]:
				rows.append(["Mode: " + m, ask.bind("mode", m)])
			rows.append(["Go to staff room", func(): teleport(Vector3(0, 40.2, 0))])
		"bans":
			rows = [["Tap a name to unban", none]]
			for uid in save.bans:
				rows.append([save.bans[uid].name, ask.bind("unban", uid)])
	if page != "main":
		rows.append(["Back", go.bind("main")])
	menu.show_rows(rows)
