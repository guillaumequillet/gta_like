require_relative "../textures"

# Modèle 3D "low poly" d'une voiture : ~110 triangles.
#   - caisse : une boîte (dessus, 2 flancs, avant, arrière)       10 triangles
#   - habitacle : boîte aux faces inclinées (toit, pare-brise,
#     lunette, 2 vitres latérales)                                10 triangles
#   - roues : 4 cylindres à 8 faces (bande de roulement + flanc)  ~88 triangles
# + un rectangle d'ombre (dessiné à part, au sol).
#
# Repère de la voiture : x vers sa droite, y vers son AVANT, z vers le haut.
# Chaque sommet : position (3), texture (3) = u*q, v*q, q (voir trapezoid),
# normale (3),
# roue (4) = centre de la roue (x, y, z) + 0 (caisse), 1 (roue arrière) ou
# 2 (roue avant) : le shader fait tourner et braquer les roues.
module CarModel
  W = Car::WIDTH / 2.0  # demi-largeur (10)
  L = Car::LENGTH / 2.0 # demi-longueur (20)
  BODY_LOW  = 2.0 # bas de caisse (garde au sol)
  BODY_TOP  = 9.0
  ROOF      = 15.0
  FLOATS    = 13
  BODY      = [0.0, 0.0, 0.0, 0.0].freeze # sommet de la caisse (pas une roue)
  SHADOW_VERTS = 6

  module_function

  # zones : rectangles de l'atlas de texture (voir Textures.car_atlas).
  def vertices(zones)
    v = []
    size = Textures::CAR_ATLAS.to_f
    uv = lambda do |zone, sub = nil|
      x, y, w, h = zones.fetch(zone)
      x, y, w, h = sub if sub
      [x / size, y / size, (x + w) / size, (y + h) / size]
    end
    # Un quadrilatère : p0 p1 en haut de la texture, p2 p3 en bas.
    quad = lambda do |p0, p1, p2, p3, rect, normal|
      u0, v0, u1, v1 = rect
      n = normalize(normal)
      [[p0, u0, v0], [p1, u1, v0], [p2, u1, v1], [p0, u0, v0], [p2, u1, v1], [p3, u0, v1]].each do |p, u, t|
        v.push(*p, u, t, 1.0, *n, *BODY)
      end
    end

    # Ombre au sol (rectangle de l'emprise) : dessinée en premier, à part.
    quad.([-W - 1, L + 1, 0], [W + 1, L + 1, 0], [W + 1, -L - 1, 0], [-W - 1, -L - 1, 0], [0, 0, 0, 0], [0, 0, 1])

    # --- Caisse.
    tx, ty, = zones[:top] # le dessin vu de haut : son haut = l'avant de la voiture
    quad.([-W, L, BODY_TOP], [W, L, BODY_TOP], [W, -L, BODY_TOP], [-W, -L, BODY_TOP],
          uv.(:top), [0, 0, 1])
    quad.([W, L, BODY_TOP], [W, -L, BODY_TOP], [W, -L, BODY_LOW], [W, L, BODY_LOW], uv.(:side), [1, 0, 0])
    quad.([-W, -L, BODY_TOP], [-W, L, BODY_TOP], [-W, L, BODY_LOW], [-W, -L, BODY_LOW], uv.(:side), [-1, 0, 0])
    quad.([W, L, BODY_TOP], [-W, L, BODY_TOP], [-W, L, BODY_LOW], [W, L, BODY_LOW], uv.(:front), [0, 1, 0])
    quad.([-W, -L, BODY_TOP], [W, -L, BODY_TOP], [W, -L, BODY_LOW], [-W, -L, BODY_LOW], uv.(:back), [0, -1, 0])

    # --- Habitacle : base (x ±9, y de +8 à -12), toit (x ±7, y de +3 à -9).
    bw = W - 1
    rw = W - 3
    bf = 8.0
    bb = -12.0
    rf = 3.0
    rb = -9.0
    # toit : la partie "toit" du dessin vu de haut
    roof_rect = [tx + (W - rw), ty + (L - rf), 2 * rw, rf - rb]
    quad.([-rw, rf, ROOF], [rw, rf, ROOF], [rw, rb, ROOF], [-rw, rb, ROOF], uv.(:top, roof_rect), [0, 0, 1])
    # Faces en trapèze (vitres) : l'image rectangulaire est plaquée avec un
    # "poids" q par coin = largeur du bord (haut ou bas). La carte graphique
    # divise par q pixel par pixel : les bords de l'image suivent exactement
    # les bords inclinés (montants en tôle), sans pli le long de la diagonale.
    trapezoid = lambda do |pts, zone, normal|
      u0, v0, u1, v1 = uv.(zone)
      n = normalize(normal)
      top = Math.sqrt(pts[0].zip(pts[1]).sum { |a, b| (a - b)**2 })
      bottom = Math.sqrt(pts[3].zip(pts[2]).sum { |a, b| (a - b)**2 })
      tex = [[u0, v0, top], [u1, v0, top], [u1, v1, bottom], [u0, v1, bottom]]
      [0, 1, 2, 0, 2, 3].each do |i|
        u, t, q = tex[i]
        v.push(*pts[i], u * q, t * q, q, *n, *BODY)
      end
    end
    trapezoid.([[rw, rf, ROOF], [-rw, rf, ROOF], [-bw, bf, BODY_TOP], [bw, bf, BODY_TOP]], :glass, [0, 6, 5])
    trapezoid.([[-rw, rb, ROOF], [rw, rb, ROOF], [bw, bb, BODY_TOP], [-bw, bb, BODY_TOP]], :glass, [0, -6, 3])
    trapezoid.([[rw, rf, ROOF], [rw, rb, ROOF], [bw, bb, BODY_TOP], [bw, bf, BODY_TOP]], :cabin_side, [6, 0, 2])
    trapezoid.([[-rw, rb, ROOF], [-rw, rf, ROOF], [-bw, bf, BODY_TOP], [-bw, bb, BODY_TOP]], :cabin_side, [-6, 0, 2])

    # --- Roues : cylindres à 8 faces, qui dépassent un peu de la caisse.
    [1, -1].each do |side|
      [WHEEL_Y, -WHEEL_Y].each { |wy| wheel(v, side, wy, uv.(:tread), uv.(:rim)) }
    end
    v
  end

  WHEEL_R = Car::WHEEL_RADIUS
  WHEEL_Y = 11.0 # position avant / arrière des roues (depuis le centre)
  SEGMENTS = 8

  # Une roue : 8 facettes pour la bande de roulement, et le flanc extérieur
  # (un octogone en éventail, texturé avec la jante).
  # side : +1 = côté droit, -1 = côté gauche.
  # half_w : demi-largeur du véhicule, radius : rayon de la roue.
  def wheel(v, side, wy, tread_uv, rim_uv, half_w = W, radius = WHEEL_R)
    outer = side * (half_w + 1.0)
    inner = side * (half_w - 2.0)
    cz = radius
    center = [side * (half_w - 0.5), wy, cz, wy.positive? ? 2.0 : 1.0] # roue avant si wy > 0
    pts = (0...SEGMENTS).map do |k|
      a = (k + 0.5) * 2 * Math::PI / SEGMENTS
      [wy + radius * Math.cos(a), cz + radius * Math.sin(a), Math.cos(a), Math.sin(a)]
    end
    vert = ->(p, u, t, n) { v.push(*p, u, t, 1.0, *n, *center) }

    u0, v0, u1, v1 = tread_uv
    pts.each_with_index do |(y0, z0, c0, s0), k|
      y1, z1, c1, s1 = pts[(k + 1) % SEGMENTS]
      n = [0, (c0 + c1) / 2, (s0 + s1) / 2]
      a = [outer, y0, z0]
      b = [outer, y1, z1]
      c = [inner, y1, z1]
      d = [inner, y0, z0]
      [[a, u0, v0], [b, u0, v1], [c, u1, v1], [a, u0, v0], [c, u1, v1], [d, u1, v0]].each { |p, u, t| vert.(p, u, t, n) }
    end

    # flanc : éventail de triangles autour du centre, jante plaquée dessus
    r0, q0, r1, q1 = rim_uv
    cu = (r0 + r1) / 2
    cv = (q0 + q1) / 2
    to_uv = ->(c, s) { [cu + c * (r1 - r0) / 2, cv - s * (q1 - q0) / 2] }
    n = [side, 0, 0]
    pts.each_with_index do |(y0, z0, c0, s0), k|
      y1, z1, c1, s1 = pts[(k + 1) % SEGMENTS]
      vert.([outer, wy, cz], cu, cv, n)
      vert.([outer, y0, z0], *to_uv.(c0 * side, s0), n)
      vert.([outer, y1, z1], *to_uv.(c1 * side, s1), n)
    end
  end

  # ------------------------------------------------------- camionnette
  # Camionnette "porteur" : cabine à l'avant (toit incliné, grand pare-brise,
  # nez court), caisson de chargement blanc plus haut derrière, châssis noir
  # et réservoirs dessous. Repère : y vers l'avant (+26), z vers le haut.
  VW = Car::TYPES[:van][:width] / 2.0  # demi-largeur du caisson (11)
  VL = Car::TYPES[:van][:length] / 2.0 # demi-longueur (26)
  CAB_W = VW - 0.5
  BOX_FRONT = 2.0 # avant du caisson
  CAB_BACK = 4.0  # arrière de la cabine (petit espace entre les deux)
  # profil de la cabine (y, z) : arrière, toit presque plat, pare-brise
  # presque vertical, petit capot, avant
  CAB_PROFILE = [[CAB_BACK, 3.0], [CAB_BACK, 21.0], [21.0, 20.5], [23.5, 11.0], [VL, 11.0], [VL, 3.0]].freeze
  BOX_LOW = 7.0
  BOX_TOP = 24.0
  VAN_WHEEL_Y = 15.0

  def van_vertices(zones)
    v = []
    size = Textures::CAR_ATLAS.to_f
    uv = lambda do |zone|
      x, y, w, h = zones.fetch(zone)
      [x / size, y / size, (x + w) / size, (y + h) / size]
    end
    push = ->(p, u, t, n) { v.push(*p, u, t, 1.0, *n, *BODY) }
    quad = lambda do |p0, p1, p2, p3, rect, normal|
      u0, v0, u1, v1 = rect
      n = normalize(normal)
      [[p0, u0, v0], [p1, u1, v0], [p2, u1, v1], [p0, u0, v0], [p2, u1, v1], [p3, u0, v1]].each do |p, u, t|
        push.(p, u, t, n)
      end
    end
    # boîte d'une seule couleur (un aplat de l'atlas sur toutes les faces)
    box = lambda do |x0, y0, x1, y1, z0, z1, zone|
      r = uv.(zone)
      quad.([x0, y1, z1], [x1, y1, z1], [x1, y0, z1], [x0, y0, z1], r, [0, 0, 1])
      quad.([x1, y1, z1], [x1, y0, z1], [x1, y0, z0], [x1, y1, z0], r, [1, 0, 0])
      quad.([x0, y0, z1], [x0, y1, z1], [x0, y1, z0], [x0, y0, z0], r, [-1, 0, 0])
      quad.([x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0], r, [0, 1, 0])
      quad.([x1, y0, z1], [x0, y0, z1], [x0, y0, z0], [x1, y0, z0], r, [0, -1, 0])
    end
    w = VW
    l = VL

    # ombre au sol
    quad.([-w - 1, l + 1, 0], [w + 1, l + 1, 0], [w + 1, -l - 1, 0], [-w - 1, -l - 1, 0], [0, 0, 0, 0], [0, 0, 1])

    # --- châssis noir et réservoirs
    box.(-9.0, -l, 9.0, 20.0, 3.0, BOX_LOW, :chassis)
    [[9.0, 11.5], [-11.5, -9.0]].each { |x0, x1| box.(x0, -10.0, x1, -2.0, 3.0, 6.5, :tank) }

    # --- caisson : flancs (avant à gauche de l'image), arrière, dessus, avant
    side = uv.(:box_side)
    flip = [side[2], side[1], side[0], side[3]]
    quad.([w, BOX_FRONT, BOX_TOP], [w, -l, BOX_TOP], [w, -l, BOX_LOW], [w, BOX_FRONT, BOX_LOW], side, [1, 0, 0])
    quad.([-w, -l, BOX_TOP], [-w, BOX_FRONT, BOX_TOP], [-w, BOX_FRONT, BOX_LOW], [-w, -l, BOX_LOW], flip, [-1, 0, 0])
    quad.([-w, -l, BOX_TOP], [w, -l, BOX_TOP], [w, -l, BOX_LOW], [-w, -l, BOX_LOW], uv.(:box_back), [0, -1, 0])
    quad.([-w, BOX_FRONT, BOX_TOP], [w, BOX_FRONT, BOX_TOP], [w, -l, BOX_TOP], [-w, -l, BOX_TOP], uv.(:box_top), [0, 0, 1])
    quad.([w, BOX_FRONT, BOX_TOP], [-w, BOX_FRONT, BOX_TOP], [-w, BOX_FRONT, BOX_LOW], [w, BOX_FRONT, BOX_LOW],
          uv.(:box_plain), [0, 1, 0])

    # --- cabine : flancs (profil à 6 côtés, texture plaquée selon la position
    # réelle : y -> horizontale, z -> verticale), puis le tour de la cabine
    u0, v0, u1, v1 = uv.(:cab_side)
    tex = ->(y, z) { [u0 + (u1 - u0) * (VL - y) / (VL - CAB_BACK), v0 + (v1 - v0) * (21.0 - z) / 18.0] }
    [CAB_W, -CAB_W].each do |x|
      pts = CAB_PROFILE.map { |y, z| [x, y, z] }
      n = normalize([x.positive? ? 1 : -1, 0, 0])
      (1...pts.size - 1).each do |k| # éventail de triangles
        [pts[0], pts[k], pts[k + 1]].each { |p| push.(p, *tex.(p[1], p[2]), n) }
      end
    end
    edge = lambda do |(ya, za), (yb, zb), zone, normal|
      quad.([CAB_W, ya, za], [-CAB_W, ya, za], [-CAB_W, yb, zb], [CAB_W, yb, zb], uv.(zone), normal)
    end
    a, b, c, d, e, f = CAB_PROFILE
    edge.(b, a, :cab_plain, [0, -1, 0])          # arrière de la cabine
    edge.(b, c, :cab_plain, [0, 0.5, 17])        # toit
    edge.(c, d, :glass, [0, 9.5, 2.5])           # pare-brise
    edge.(d, e, :cab_plain, [0, 0, 1])           # capot
    edge.(e, f, :front, [0, 1, 0])               # avant (calandre, phares)

    # --- roues
    r = Car::TYPES[:van][:wheel]
    [1, -1].each do |s|
      [VAN_WHEEL_Y, -VAN_WHEEL_Y].each { |wy| wheel(v, s, wy, uv.(:tread), uv.(:rim), CAB_W, r) }
    end
    v
  end

  def normalize(n)
    len = Math.sqrt(n.sum { |c| c * c })
    n.map { |c| c / len }
  end
end
