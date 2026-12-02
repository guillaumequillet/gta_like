require_relative "mesh"
require_relative "world_mesh"

# Ce qui change d'une image à l'autre (ou suit la caméra), reconstruit à
# chaque image : arbres et personnages face à la caméra, têtes des feux,
# poteaux arrachés, fumée, repères de la mission.
# build renvoie deux maillages : [au sol (transparent), opaque].
class DynamicScene
  LIGHT_DARK = Mesh.rgba([40, 42, 44]).freeze # boîtier des feux
  MARK_COLOR = [1.0, 0.84, 0.16, 1.0].freeze  # jaune (brille aussi la nuit)
  ZONE_FILL  = [1.0, 0.84, 0.16, 0.28].freeze
  ZONE_EDGE  = [1.0, 0.84, 0.16, 0.85].freeze

  def initialize(atlas, scenery:, crowd:, player:, particles:, mission:)
    @atlas = atlas
    @scenery = scenery
    @crowd = crowd
    @player = player
    @particles = particles
    @mission = mission
    @white = atlas.white
  end

  # show_player : le joueur est à pied (sinon il est dans sa voiture).
  def build(camera, show_player)
    ground = Mesh.new
    opaque = Mesh.new
    right, up = camera.billboard_axes
    camera.nearby(@scenery.items, 40).each { |it| add_scenery(ground, opaque, it, camera, right, up) }
    @particles.list.each do |p|
      img, size = @particles.look(p)
      opaque.sprite([p.x, p.y, p.z], size, size, right, up, @atlas.add(img))
    end
    add_mission_marks(ground, opaque) if @mission.active?
    add_people(ground, opaque, camera, show_player)
    [ground, opaque]
  end

  private

  def add_scenery(ground, opaque, it, camera, right, up)
    case it
    when Scenery::Tree
      s = it.scale
      # caméra dans le feuillage : on ne le dessine pas (il boucherait la vue)
      return if Math.hypot(it.x - camera.eye[0], it.y - camera.eye[1]) < 26 * s

      opaque.standing([it.x, it.y, @scenery.ground_z(it.x, it.y)], Textures::TREE_W * s, Textures::TREE_H * s, right, up,
                      @atlas.add(it.sprite))
    when Scenery::Sign
      add_falling_sign(opaque, it) if it.fallen
    when Scenery::Lamp, Scenery::Light
      if !it.fallen
        add_light_head(opaque, it) if it.is_a?(Scenery::Light)
      elsif it.fall_t < Scenery::FALL_TIME
        add_falling(opaque, it) # en train de basculer
      else
        add_fallen(ground, it)  # couché au sol
      end
    end
  end

  # ------------------------------------------------------------- mission

  # Flèche jaune qui flotte au-dessus de l'objectif, zone de livraison
  # peinte au sol.
  def add_mission_marks(ground, opaque)
    bob = Math.sin(Gosu.milliseconds / 250.0) * 2.5
    tx, ty = @mission.target
    add_mark_arrow(opaque, tx, ty, (@mission.state == :fetch ? 26.0 : 34.0) + bob)
    return unless @mission.state == :deliver

    z = @mission.zone
    ground.flat(z.x - z.hw, z.y - z.hh, z.x + z.hw, z.y + z.hh, 0.12, @white, ZONE_FILL)
    e = 2.0 # bordure
    [[z.x - z.hw, z.y - z.hh, z.x + z.hw, z.y - z.hh + e], [z.x - z.hw, z.y + z.hh - e, z.x + z.hw, z.y + z.hh],
     [z.x - z.hw, z.y - z.hh, z.x - z.hw + e, z.y + z.hh], [z.x + z.hw - e, z.y - z.hh, z.x + z.hw, z.y + z.hh]]
      .each { |x0, y0, x1, y1| ground.flat(x0, y0, x1, y1, 0.14, @white, ZONE_EDGE) }
  end

  # Pyramide renversée (pointe en bas, en z), qui tourne doucement.
  def add_mark_arrow(mesh, x, y, z)
    r = 5.0
    h = 9.0
    a0 = Gosu.milliseconds / 600.0
    base = (0..3).map { |k| a = a0 + k * Math::PI / 2; [x + Math.cos(a) * r, y + Math.sin(a) * r, z + h] }
    tip = [x, y, z]
    4.times do |k|
      p, q = base[k], base[(k + 1) % 4]
      n = Geom.normalize(Geom.cross([q[0] - p[0], q[1] - p[1], 0.0], Geom.sub(tip, p)))
      out = [(p[0] + q[0]) / 2 - x, (p[1] + q[1]) / 2 - y] # vers l'extérieur de la flèche
      n = n.map(&:-@) if n[0] * out[0] + n[1] * out[1] < 0
      mesh.quad(p, q, tip, tip, @white, n, MARK_COLOR)
    end
    mesh.quad(base[0], base[1], base[2], base[3], @white, Mesh::UP, MARK_COLOR)
  end

  # ---------------------------------------------------------- personnages

  # Piétons et joueur : images debout tournées vers la caméra ; on choisit
  # la vue de la planche selon d'où la caméra regarde le personnage.
  def add_people(ground, opaque, camera, show_player)
    shadow_uv = @atlas.add(Crowd.shadow)
    people = camera.nearby(@crowd.peds, 20).map { |p| [p, p.down?] }
    people << [@player, false] if show_player
    rx, ry = Geom.right(camera.heading) # droite de l'écran, au sol

    people.each do |p, down|
      gz = @scenery.ground_z(p.x, p.y)
      if down # corps au sol : toujours à plat
        img, alpha = p.sprite
        ground.flat_rot(p.x, p.y, gz, img.width, img.height, p.angle, @atlas.add(img), [1, 1, 1, alpha])
        next
      end

      ground.flat_rot(p.x, p.y, gz, 9, 9, 0, shadow_uv) # ombre ronde
      # angle entre la direction du personnage et la caméra (0 = il nous fait face)
      rel = (Gosu.angle(p.x, p.y, camera.eye[0], camera.eye[1]) - p.angle) % 360
      view = ((rel + 22.5) / 45).floor % 8
      mirror = view > 4
      img = p.sheet[[mirror ? 8 - view : view, p.stride]]
      opaque.billboard(p.x, p.y, img.width, img.height, rx, ry, @atlas.add(img), mirror, z: gz + p.bob)
    end
  end

  # ------------------------------------------------------ feux et poteaux

  # Tête de feu : boîtier sombre, la face éclairée tournée vers les voitures.
  def add_light_head(mesh, l)
    state = @scenery.light_state(l.axis, l.offset, l.phases)
    z0, z1 = Scenery::LIGHT_HEAD.map { |z| z + @scenery.ground_z(l.x, l.y) }
    front = [@atlas.add(@scenery.art[:light_faces][state]), Mesh::WHITE]
    face = Mesh::FACE_OF[[l.fx, l.fy]]
    unless face # tourné en biais (diagonale) : boîte orientée, dessus uni
      mesh.obox(l.x, l.y, l.fx, l.fy, 2.0, 2.5, z0, z1, front, [@white, LIGHT_DARK])
      return
    end

    wide_x = l.fx.zero?
    hx = wide_x ? 2.5 : 2.0
    hy = wide_x ? 2.0 : 2.5
    sides = Mesh.sides(@white, LIGHT_DARK).merge(face => front)
    top = [@atlas.add(@scenery.light_top(face, state)), Mesh::WHITE]
    mesh.box(l.x - hx, l.y - hy, l.x + hx, l.y + hy, z0, z1, sides, top)
  end

  # Repère d'un poteau qui bascule : axe du poteau (incliné de "tilt" degrés
  # dans le sens de la chute) et une direction perpendiculaire, au sol.
  def falling_axes(it, tilt)
    t = Geom.rad(tilt)
    ux, uy = Geom.forward(it.fallen) # direction de la chute, au sol
    [[ux * Math.sin(t), uy * Math.sin(t), Math.cos(t)], [-uy, ux, 0.0]]
  end

  # Poteau qui bascule autour de son pied, dans le sens du choc.
  def add_falling(mesh, it)
    lamp = it.is_a?(Scenery::Lamp)
    len = lamp ? Scenery::POLE_H : Scenery::LIGHT_HEAD.last
    axis, side = falling_axes(it, @scenery.tilt(it))
    gz = @scenery.ground_z(it.x, it.y)
    mesh.beam([it.x, it.y, gz], axis, len, 1.0, side, @white, WorldMesh::POLE)
    # tête (lampe ou boîtier du feu) au bout du poteau
    head_base = [it.x + axis[0] * (len - 3), it.y + axis[1] * (len - 3), gz + axis[2] * (len - 3)]
    mesh.beam(head_base, axis, 5.0, lamp ? 2.5 : 2.2, side, @white, lamp ? WorldMesh::HEAD : LIGHT_DARK)
  end

  # Poteau arraché, couché au sol dans le sens du choc.
  def add_fallen(mesh, it)
    lamp = it.is_a?(Scenery::Lamp)
    len = lamp ? Scenery::POLE_H : Scenery::LIGHT_POLE_H + 6
    ux, uy = Geom.forward(it.fallen)
    ex = it.x + ux * len
    ey = it.y + uy * len
    px = -uy * 1.2
    py = ux * 1.2
    z = @scenery.ground_z(it.x, it.y)
    mesh.quad([it.x - px, it.y - py, z], [it.x + px, it.y + py, z], [ex + px, ey + py, z], [ex - px, ey - py, z],
              @white, Mesh::UP, WorldMesh::POLE)
    head = lamp ? @scenery.art[:lamp_head] : @scenery.light_top(:north, :red)
    mesh.flat_rot(ex, ey, z, head.width * 1.3, head.height * 1.3, it.fallen, @atlas.add(head))
  end

  # Panneau arraché : le poteau bascule (puis reste couché), la plaque à
  # deux faces suit, toujours dans le prolongement du poteau.
  def add_falling_sign(mesh, it)
    tilt = @scenery.tilt(it)
    axis, side = falling_axes(it, tilt)
    z0 = Scenery::SIGN_POLE
    plates = @scenery.art[:sign_plates][it.kind]
    w = plates[:front].width
    lift = 1.2 # couché : au-dessus du sol (le poteau a une épaisseur)
    base = [it.x, it.y, @scenery.ground_z(it.x, it.y) + lift * Math.sin(Geom.rad(tilt))]
    r0 = [it.fy.to_f, -it.fx.to_f, 0.0]
    d = Geom.dot(r0, axis)
    right = Geom.normalize(r0.zip(axis).map { |p, q| p - q * d }) || side
    normal = Geom.cross(axis, right)
    # poteau derrière la plaque, comme debout
    pole_base = base.zip(normal).map { |p, n| p - n * WorldMesh::BACK_POLE }
    mesh.beam(pole_base, axis, z0 + w / 2.0, 0.8, side, @white, WorldMesh::POLE)
    [[:front, WorldMesh::PLATE_GAP, 1], [:back, -WorldMesh::PLATE_GAP, -1]].each do |face, off, dir|
      at = (0..2).map { |k| base[k] + axis[k] * z0 + normal[k] * off }
      mesh.standing(at, w, w, right.map { |v| v * dir }, axis, @atlas.add(plates[face]))
    end
  end
end
