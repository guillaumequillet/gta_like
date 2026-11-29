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
  BASE_SHADOW = [0.0, 0.0, 0.0, 60 / 255.0].freeze
  BASE_WIDTH = 4 # largeur de l'ombre au pied des immeubles
  POLE  = Mesh.rgba([78, 80, 86]).freeze
  POLE_DARK = Mesh.rgba([50, 52, 56]).freeze
  PLATE_GAP = 0.06 # demi-écart entre les deux faces d'une plaque (le moins possible)
  BACK_POLE = PLATE_GAP + 0.85 # poteau des panneaux collé derrière la plaque
  TRUNK = Mesh.rgba([92, 66, 42]).freeze

  # ranges : objet -> { opaque: [premier sommet, nombre], ground: [...] }
  attr_reader :opaque, :ground_alpha, :roof_alpha, :ranges

  def initialize(atlas, buildings, scenery, city)
    @atlas = atlas
    @opaque = Mesh.new
    @ground_alpha = Mesh.new
    @roof_alpha = Mesh.new
    @ranges = {}.compare_by_identity
    @white = atlas.white
    @round = @atlas.add(scenery.art[:round_shadow])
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
    edge = Textures.shade(Textures::FACADE_COLORS.fetch(e.building.style), -Textures::EDGE_SHADE)
    e.walls.each do |side, walls|
      normal = Mesh::NORMALS[side]
      # bouts de mur partagés par deux murs alignés : pas un angle de l'immeuble
      ends = Hash.new(0)
      walls.each { |w| ends[[w.ax, w.ay]] += 1; ends[[w.bx, w.by]] += 1 }
      awnings = walls.select(&:awning)
      walls.each do |w|
        top = w.floors.map(&:first).max
        corner = []
        corner << :left if ends[[w.ax, w.ay]] == 1
        corner << :right if ends[[w.bx, w.by]] == 1
        w.floors.each do |floor, img, kind|
          h0 = floor * FLOOR
          h1 = h0 + FLOOR
          # trait sur le contour de l'immeuble : angles et haut du dernier étage
          sides = floor == top ? corner + [:top] : corner
          img = Textures.edged(img, edge, sides) unless sides.empty?
          @opaque.quad([w.ax, w.ay, h1], [w.bx, w.by, h1], [w.bx, w.by, h0], [w.ax, w.ay, h0],
                       @atlas.add(img), normal, gray(ambient(h1)), gray(ambient(h0)))
          add_reliefs(w, normal, h1, e.building.style, kind)
        end
        next unless w.awning

        # stores voisins : un seul contour pour l'ensemble
        alone = []
        alone << :left unless awnings.any? { |o| [o.bx, o.by] == [w.ax, w.ay] }
        alone << :right unless awnings.any? { |o| [o.ax, o.ay] == [w.bx, w.by] }
        add_awning(w, normal, alone)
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
      # ombre ronde sur le toit, juste sous l'équipement (qui la dépasse un peu)
      @roof_alpha.flat(p.x0 - 3, p.y0 - 3, p.x1 + 3, p.y1 + 3, base + 0.05, @round)
    end
  end

  # Encadrements et appuis des fenêtres / portes : petits volumes qui sortent
  # du mur, posés sur le dessin de la façade.
  def add_reliefs(w, normal, h1, style, kind)
    @reliefs ||= {}
    list = @reliefs[[style, kind]] ||= Textures.facade_reliefs(style, kind)
    return if list.empty?

    t = Config::TILE.to_f
    ux = (w.bx - w.ax) / t # le long du mur, de gauche à droite vu de dehors
    uy = (w.by - w.ay) / t
    nx, ny, = normal
    list.each do |x0, x1, y0, y1, depth, col|
      slab(w.ax + ux * x0, w.ay + uy * x0, ux, uy, x1 + 1 - x0, nx, ny, depth,
           h1 - (y1 + 1), h1 - y0, Mesh.rgba(col))
    end
  end

  # Pavé collé au mur : départ (x, y) sur le mur, longueur "len" le long de
  # (ux, uy), avancée "depth" selon la normale, de z0 à z1. Faces : devant,
  # dessus, dessous, deux côtés (pas l'arrière, contre le mur).
  def slab(x, y, ux, uy, len, nx, ny, depth, z0, z1, color)
    a = [x, y]
    b = [x + ux * len, y + uy * len]
    fa = [a[0] + nx * depth, a[1] + ny * depth]
    fb = [b[0] + nx * depth, b[1] + ny * depth]
    uv = @white
    up = Mesh::UP
    q = ->(p0, p1, p2, p3, n) { @opaque.quad(p0, p1, p2, p3, uv, n, color) }
    q.([*fa, z1], [*fb, z1], [*fb, z0], [*fa, z0], [nx, ny, 0.0])                 # devant
    q.([*a, z1], [*b, z1], [*fb, z1], [*fa, z1], up)                              # dessus
    q.([*fa, z0], [*fb, z0], [*b, z0], [*a, z0], [0.0, 0.0, -1.0])                # dessous
    q.([*a, z1], [*fa, z1], [*fa, z0], [*a, z0], [-ux, -uy, 0.0])                 # côté gauche
    q.([*fb, z1], [*b, z1], [*b, z0], [*fb, z0], [ux, uy, 0.0])                   # côté droit
  end

  AWNING_TOP = 22.0   # hauteur du store contre le mur
  AWNING_DROP = 3.5   # il descend de 3,5 pixels... (bas du bord à 15,5 : au-dessus des têtes)
  AWNING_OUT = 7.0    # ... en avançant de 7 pixels
  EDGE_H = 3.0        # hauteur de la bande du bord

  # Store au-dessus d'une vitrine : toile inclinée qui sort du mur, puis
  # une bande droite qui pend au bord.
  def add_awning(w, normal, alone)
    @awning_img ||= {}
    toile, edge = @awning_img[w.awning] ||= [Textures.awning(w.awning), Textures.awning_edge(w.awning)]
    line = Textures.shade(w.awning, -Textures::EDGE_SHADE - 30) # la bande est déjà assombrie
    toile = Textures.edged(toile, Textures.shade(w.awning, -Textures::EDGE_SHADE), alone) unless alone.empty?
    edge = Textures.edged(edge, line, alone + [:bottom])
    nx, ny, = normal
    top = AWNING_TOP
    low = top - AWNING_DROP
    ox = nx * AWNING_OUT
    oy = ny * AWNING_OUT
    slope = [nx * 0.58, ny * 0.58, 0.81] # normale de la toile (vers le haut et l'extérieur)
    @opaque.quad([w.ax, w.ay, top], [w.bx, w.by, top], [w.bx + ox, w.by + oy, low], [w.ax + ox, w.ay + oy, low],
                 @atlas.add(toile), slope)
    @opaque.quad([w.ax + ox, w.ay + oy, low], [w.bx + ox, w.by + oy, low],
                 [w.bx + ox, w.by + oy, low - EDGE_H], [w.ax + ox, w.ay + oy, low - EDGE_H],
                 @atlas.add(edge), normal)
    # ombre du store sur le trottoir, devant la vitrine
    sx = nx * (AWNING_OUT + 3)
    sy = ny * (AWNING_OUT + 3)
    @ground_alpha.quad([w.ax, w.ay, 0], [w.bx, w.by, 0], [w.bx + sx, w.by + sy, 0], [w.ax + sx, w.ay + sy, 0],
                       @white, Mesh::UP, AWNING_SHADOW)
  end

  AWNING_SHADOW = [0.0, 0.0, 0.0, 40 / 255.0].freeze

  # Ombre douce au pied des murs, tout autour de l'immeuble (bandes sans
  # recouvrement : nord et sud sur toute la largeur, est et ouest entre les deux).
  def add_building_shadow(b)
    t = Config::TILE
    x0 = b.tx * t
    y0 = b.ty * t
    x1 = x0 + b.tw * t
    y1 = y0 + b.th * t
    w = BASE_WIDTH
    [[x0 - w, y0 - w, x1 + w, y0], [x0 - w, y1, x1 + w, y1 + w],
     [x0 - w, y0, x0, y1], [x1, y0, x1 + w, y1]].each do |ax, ay, bx, by|
      @ground_alpha.flat(ax, ay, bx, by, 0, @white, BASE_SHADOW)
    end
  end

  # Ombre ronde au sol, centrée sous l'objet (w x h).
  def round_shadow(x, y, w, h)
    @ground_alpha.flat(x - w / 2.0, y - h / 2.0, x + w / 2.0, y + h / 2.0, 0, @round)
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
    when Scenery::Sign  then add_sign(it, sc)
    end
    @ranges[it] = { opaque: [o0, @opaque.count - o0], ground: [g0, @ground_alpha.count - g0] }
  end

  # Arbre : son ombre seulement (l'arbre est une image face à la caméra,
  # dessinée à chaque image par gl_world).
  def add_tree(t, _sc)
    s = t.scale
    round_shadow(t.x, t.y, 20 * s, 20 * s)
  end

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
    round_shadow(x, y, 7, 7)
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

  BENCH_SIDE = Mesh.rgba([128, 86, 50]).freeze
  BENCH_LEG = Mesh.rgba([50, 52, 58]).freeze
  FACE_OF = { [0, -1] => :north, [0, 1] => :south, [-1, 0] => :west, [1, 0] => :east }.freeze

  # Banc "carré" : une assise, un dossier et deux pieds, en pavés simples ;
  # les planches sont dessinées sur le dessus de l'assise et le devant du
  # dossier. "along" : dans la longueur, "depth" : vers l'avant.
  def add_bench(b, sc)
    ax, ay = b.dx.zero? ? [1, 0] : [0, 1]
    round_shadow(b.x, b.y, ax.zero? ? 12 : 20, ax.zero? ? 20 : 12)
    parts = sc.art[:bench]
    plain = Mesh::NORMALS.keys.to_h { |k| [k, [@white, BENCH_SIDE]] }
    block = lambda do |a0, a1, d0, d1, z0, z1, sides, top|
      xs = [a0, a1].product([d0, d1]).map { |a, d| b.x + ax * a + b.dx * d }
      ys = [a0, a1].product([d0, d1]).map { |a, d| b.y + ay * a + b.dy * d }
      @opaque.box(xs.min, ys.min, xs.max, ys.max, z0, z1, sides, top)
    end
    # pieds
    legs = Mesh::NORMALS.keys.to_h { |k| [k, [@white, BENCH_LEG]] }
    [-6.5, 5.5].each { |a| block.(a, a + 1, -3, 2, 0, 4, legs, [@white, BENCH_LEG]) }
    # assise : planches dessus
    block.(-8, 8, -2.5, 2.5, 4, 6, plain, [@atlas.add(parts[:seat]), Mesh::WHITE])
    # dossier : planches devant
    back = plain.merge(FACE_OF[[b.dx, b.dy]] => [@atlas.add(parts[:back]), Mesh::WHITE])
    block.(-8, 8, -3.5, -2, 6, 12, back, [@white, BENCH_SIDE])
  end

  PHONE_METAL = Mesh.rgba(Textures::PHONE_METAL).freeze
  PHONE_DARK  = Mesh.rgba([96, 100, 108]).freeze
  PHONE_BLUE  = Mesh.rgba(Textures::PHONE_BLUE).freeze

  # Téléphone public : pied, boîtier (appareil du côté (dx, dy)), deux
  # panneaux latéraux et un auvent. a : le long du trottoir, f : vers l'avant.
  def add_booth(b, sc)
    ax, ay = b.dx.zero? ? [1, 0] : [0, 1]
    round_shadow(b.x + b.dx, b.y + b.dy, ax.zero? ? 10 : 14, ax.zero? ? 14 : 10)
    art = sc.art[:booth]
    front = FACE_OF[[b.dx, b.dy]]
    across = [FACE_OF[[ax, ay]], FACE_OF[[-ax, -ay]]]
    plain = ->(col) { Mesh::NORMALS.keys.to_h { |k| [k, [@white, col]] } }
    block = lambda do |a0, a1, f0, f1, z0, z1, sides, top|
      xs = [a0, a1].product([f0, f1]).map { |a, f| b.x + ax * a + b.dx * f }
      ys = [a0, a1].product([f0, f1]).map { |a, f| b.y + ay * a + b.dy * f }
      @opaque.box(xs.min, ys.min, xs.max, ys.max, z0, z1, sides, top)
    end
    block.(-1, 1, -1.5, 0.5, 0, 9, plain.(PHONE_DARK), [@white, PHONE_DARK])                 # pied
    box = plain.(PHONE_METAL).merge(front => [@atlas.add(art[:front]), Mesh::WHITE])
    block.(-4, 4, -2, 1.5, 9, 19, box, [@white, PHONE_METAL])                               # boîtier
    hood = plain.(PHONE_BLUE).merge(across.to_h { |k| [k, [@atlas.add(art[:hood]), Mesh::WHITE]] })
    [[-5, -4], [4, 5]].each { |a0, a1| block.(a0, a1, -2, 4, 8, 21, hood, [@white, PHONE_BLUE]) } # panneaux
    block.(-5, 5, -2, 4, 21, 22.5, plain.(PHONE_BLUE), [@atlas.add(art[:roof]), Mesh::WHITE]) # auvent
  end

  # Le poteau du feu est fixe (poteau carré) ; la tête (qui change de
  # couleur) est dessinée à part, à chaque image.
  def add_light_pole(l)
    round_shadow(l.x, l.y, 7, 7)
    pole = [@white, POLE]
    cube(l.x, l.y, 1.0, 1.0, 0, Scenery::LIGHT_POLE_H, pole, pole)
  end

  # Panneau : poteau carré + plaque à deux faces (dessin devant, dos gris
  # derrière), tournée vers (fx, fy).
  def add_sign(s, sc)
    round_shadow(s.x, s.y, 7, 7)
    plates = sc.art[:sign_plates][s.kind]
    w = plates[:front].width
    z0 = Scenery::SIGN_POLE
    pole = [@white, POLE]
    # poteau derrière la plaque (il ne doit pas traverser la face avant)
    cube(s.x - s.fx * BACK_POLE, s.y - s.fy * BACK_POLE, 0.8, 0.8, 0, z0 + w / 2.0, pole, pole)
    rx = s.fy.to_f # droite de la plaque, vue de devant
    ry = -s.fx.to_f
    [[:front, PLATE_GAP, 1], [:back, -PLATE_GAP, -1]].each do |side, off, dir|
      cx = s.x + s.fx * off
      cy = s.y + s.fy * off
      hx = rx * dir * w / 2.0
      hy = ry * dir * w / 2.0
      @opaque.quad([cx - hx, cy - hy, z0 + w], [cx + hx, cy + hy, z0 + w], [cx + hx, cy + hy, z0], [cx - hx, cy - hy, z0],
                   @atlas.add(plates[side]), [s.fx * dir.to_f, s.fy * dir.to_f, 0.0])
    end
  end
end
