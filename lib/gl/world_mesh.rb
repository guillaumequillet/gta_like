require_relative "mesh"
require_relative "atlas"

# Construit, une fois pour toutes, la géométrie fixe du monde :
#   opaque       : bâtiments (murs étage par étage, toits, équipements),
#                  mobilier (troncs, feuillages, poteaux, bancs, cabines)
#   ground_alpha : ombres posées au sol (bâtiments, arbres, poteaux...)
#   roof_alpha   : ombres des équipements sur les toits
# Pour les poteaux (arrachables), on retient quels sommets leur appartiennent.
class WorldMesh
  FLOOR = Textures::FLOOR
  SHADOW = [0.0, 0.0, 0.0, 80 / 255.0].freeze
  ROOF_SHADOW = [0.0, 0.0, 0.0, 70 / 255.0].freeze
  TRUNK = Mesh.rgba([92, 66, 42]).freeze
  POLE  = Mesh.rgba([78, 80, 86]).freeze
  POLE_DARK = Mesh.rgba([50, 52, 56]).freeze
  BENCH_BACK = Mesh.rgba([92, 62, 38]).freeze
  BENCH_SEAT = Mesh.rgba([120, 84, 52]).freeze

  # ranges : objet -> { opaque: [premier sommet, nombre], ground: [...] }
  attr_reader :opaque, :ground_alpha, :roof_alpha, :ranges

  def initialize(atlas, buildings, scenery, city)
    @atlas = atlas
    @opaque = Mesh.new
    @ground_alpha = Mesh.new
    @roof_alpha = Mesh.new
    @ranges = {}.compare_by_identity
    @white = atlas.white
    buildings.entries.each { |e| add_building(e) }
    city.buildings.each { |b| add_building_shadow(b) }
    scenery.items.each { |it| add_scenery(it, scenery) }
  end

  private

  def gray(f) = [f, f, f, 1.0]

  # Le pied des murs est un peu plus sombre (occlusion ambiante).
  def ambient(h) = 0.72 + 0.28 * [h / 36.0, 1.0].min

  # ------------------------------------------------------------ bâtiments

  def add_building(e)
    e.walls.each do |side, walls|
      normal = Mesh::NORMALS[side]
      walls.each do |w|
        w.floors.each do |floor, img|
          h0 = floor * FLOOR
          h1 = h0 + FLOOR
          @opaque.quad([w.ax, w.ay, h1], [w.bx, w.by, h1], [w.bx, w.by, h0], [w.ax, w.ay, h0],
                       @atlas.add(img), normal, gray(ambient(h1)), gray(ambient(h0)))
        end
      end
    end

    t = Config::TILE
    e.roof.each do |wx, wy, layers|
      layers.each { |img| @opaque.flat(wx, wy, wx + t, wy + t, e.height, @atlas.add(img)) }
    end

    e.props.each do |p|
      base = e.height
      color = Mesh.rgba(p.colors[:north][0])
      sides = Mesh::NORMALS.keys.to_h { |s| [s, [@white, color]] }
      @opaque.box(p.x0, p.y0, p.x1, p.y1, base, base + p.h, sides, [@atlas.add(p.top), Mesh::WHITE])
      s = p.h * 0.6 # ombre sur le toit, vers le bas-droite
      @roof_alpha.flat(p.x0 + s, p.y0 + s, p.x1 + s, p.y1 + s, base + 0.05, @white, ROOF_SHADOW)
    end
  end

  # Ombre portée au sol, vers le bas-droite, plus longue si l'immeuble est haut.
  def add_building_shadow(b)
    t = Config::TILE
    bx = b.tx * t
    by = b.ty * t
    bw = b.tw * t
    bh = b.th * t
    len = b.floors * Tilemap::SHADOW_PER_FLOOR
    @ground_alpha.flat(bx + bw, by + len, bx + bw + len, by + len + bh, 0, @white, SHADOW)
    @ground_alpha.flat(bx + len, by + bh, bx + len + bw, by + bh + len, 0, @white, SHADOW)
  end

  # -------------------------------------------------------------- mobilier

  def add_scenery(it, sc)
    o0 = @opaque.count
    g0 = @ground_alpha.count
    case it
    when Scenery::Tree  then add_tree(it, sc)
    when Scenery::Lamp  then add_lamp(it, sc)
    when Scenery::Bench then add_bench(it, sc)
    when Scenery::Booth then add_booth(it, sc)
    when Scenery::Light then add_light_pole(it)
    end
    @ranges[it] = { opaque: [o0, @opaque.count - o0], ground: [g0, @ground_alpha.count - g0] }
  end

  # Arbre "low poly" : un tronc carré + deux cubes de feuillage empilés.
  def add_tree(t, sc)
    s = t.scale
    sh = sc.art[:tree_shadow]
    @ground_alpha.flat_rot(t.x + 7 * s, t.y + 7 * s, 0, sh.width * s, sh.height * s, 0, @atlas.add(sh))
    trunk_top = Scenery::TRUNK_H * s
    bark = [@atlas.add(sc.art[:bark]), Mesh::WHITE]
    cube(t.x, t.y, 1.5 * s, 1.5 * s, 0, trunk_top + 1, bark, bark)
    low = [@atlas.add(t.low), Mesh::WHITE]
    high = [@atlas.add(t.high), LEAF_TOP]
    cube(t.x, t.y, 9 * s, 9 * s, trunk_top, trunk_top + 9 * s, low, low)
    cube(t.x - 2 * s, t.y - 2 * s, 6 * s, 6 * s, trunk_top + 9 * s, trunk_top + 15 * s, high, high)
  end

  LEAF_TOP = [0.92, 1.0, 0.88, 1.0].freeze

  # Boîte centrée en (x, y), demi-tailles (hx, hy), même apparence sur les 4 côtés.
  def cube(x, y, hx, hy, z0, z1, side, top)
    @opaque.box(x - hx, y - hy, x + hx, y + hy, z0, z1, Mesh::NORMALS.keys.to_h { |k| [k, side] }, top)
  end

  BULB = Mesh.rgba([250, 236, 170]).freeze
  HEAD = Mesh.rgba([120, 124, 130]).freeze

  # Lampadaire "low poly" : poteau carré, bras et tête en boîtes ; la face de
  # la tête tournée vers la route est l'ampoule.
  def add_lamp(l, _sc)
    x = l.x
    y = l.y
    @ground_alpha.quad([x - 1, y, 0], [x + 1, y, 0], [x + 13, y + 11, 0], [x + 11, y + 13, 0],
                       @white, Mesh::UP, Mesh.rgba([0, 0, 0, 60]))
    h = Scenery::POLE_H
    pole = [@white, POLE]
    cube(x, y, 1.0, 1.0, 0, h, pole, pole)
    hx = x + l.dx * Scenery::ARM_LEN
    hy = y + l.dy * Scenery::ARM_LEN
    arm = [@white, POLE_DARK]
    @opaque.box([x, hx].min - 0.8, [y, hy].min - 0.8, [x, hx].max + 0.8, [y, hy].max + 0.8,
                h - 1.6, h, Mesh::NORMALS.keys.to_h { |k| [k, arm] }, arm)
    # tête : 6 de long dans le sens de la route, 4 de large
    ax = l.dx.zero? ? 2.0 : 3.0
    ay = l.dx.zero? ? 3.0 : 2.0
    sides = Mesh::NORMALS.keys.to_h { |k| [k, [@white, HEAD]] }
    sides[{ [0, -1] => :north, [0, 1] => :south, [-1, 0] => :west, [1, 0] => :east }[[l.dx, l.dy]]] = [@white, BULB]
    @opaque.box(hx - ax, hy - ay, hx + ax, hy + ay, h - 2.5, h + 0.5, sides, [@white, HEAD])
  end

  def add_bench(b, sc)
    along_x = b.dx.zero?
    ax = along_x ? 1 : 0
    ay = 1 - ax
    sh = sc.art[:small_shadow]
    @ground_alpha.flat_rot(b.x + 3, b.y + 3, 0, sh.width * 1.1, sh.height * 0.7, along_x ? 0 : 90, @atlas.add(sh))
    # dossier (côté façade) puis assise
    bx = b.x - b.dx * 3.5
    by = b.y - b.dy * 3.5
    hx = ax * 7 + b.dx.abs * 1
    hy = ay * 7 + b.dy.abs * 1
    back = Mesh::NORMALS.keys.to_h { |s| [s, [@white, BENCH_BACK]] }
    @opaque.box(bx - hx, by - hy, bx + hx, by + hy, 0, 9, back, [@white, BENCH_BACK])
    sx = ax * 7 + b.dx.abs * 2.5
    sy = ay * 7 + b.dy.abs * 2.5
    seat = Mesh::NORMALS.keys.to_h { |s| [s, [@white, BENCH_SEAT]] }
    @opaque.box(b.x - sx, b.y - sy, b.x + sx, b.y + sy, 0, 4, seat,
                [@atlas.add(sc.art[:bench_seat][along_x]), Mesh::WHITE])
  end

  def add_booth(b, sc)
    sh = sc.art[:small_shadow]
    @ground_alpha.flat_rot(b.x + 6, b.y + 6, 0, sh.width * 1.2, sh.height * 1.2, 0, @atlas.add(sh))
    side = [@atlas.add(sc.art[:booth_side]), Mesh::WHITE]
    sides = Mesh::NORMALS.keys.to_h { |s| [s, side] }
    @opaque.box(b.x - 5, b.y - 5, b.x + 5, b.y + 5, 0, 22, sides, [@atlas.add(sc.art[:booth_top]), Mesh::WHITE])
  end

  # Le poteau du feu est fixe (poteau carré) ; la tête (qui change de
  # couleur) est dessinée à part, à chaque image.
  def add_light_pole(l)
    pole = [@white, POLE]
    cube(l.x, l.y, 1.0, 1.0, 0, Scenery::LIGHT_POLE_H, pole, pole)
  end
end
