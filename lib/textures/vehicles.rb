# Véhicules : textures des modèles 3D de la voiture et de la camionnette.
module Textures
  module_function

  CAR_COLORS = [
    [196, 44, 44, 255],   # rouge
    [40, 90, 170, 255],   # bleu
    [230, 190, 40, 255],  # jaune
    [230, 230, 226, 255], # blanc
    [40, 40, 44, 255],    # noir
    [60, 140, 80, 255]    # vert
  ].freeze

  CAR_PAD = 3 # marge du dessin vu de haut (roues qui dépassent + contour)

  # Voiture vue de dessus, avant vers le HAUT (Canvas). Sert au capot, au
  # coffre et au toit du modèle 3D. width x length = carrosserie ; les roues
  # dépassent de 2 pixels de chaque côté. Éléments placés en proportion.
  # (Les phares sont sur les faces avant / arrière du modèle, pas ici.)
  def car_canvas(body, width, length)
    pad = CAR_PAD # place pour les roues qui dépassent + le contour
    w = width + pad * 2
    h = length + 2
    c = Canvas.new(w, h)
    glass = [70, 100, 132, 255]
    shine = [150, 185, 210, 255]
    tire  = [28, 28, 30, 255]
    x0 = pad              # flanc gauche
    x1 = pad + width - 1  # flanc droit
    y0 = 1                # avant
    at = ->(f) { y0 + (length * f).round } # position le long de la voiture
    rect = ->(ax, ay, bx, by, col) { (ax..bx).each { |x| (ay..by).each { |y| c.set(x, y, col) } } }

    # Roues : avant et arrière, qui dépassent des flancs.
    wheel = (length * 0.17).round
    [at.(0.14), at.(0.68)].each do |wy|
      rect.(x0 - 2, wy, x0, wy + wheel - 1, tire)
      rect.(x1, wy, x1 + 2, wy + wheel - 1, tire)
    end

    # Carrosserie.
    rect.(x0, y0, x1, y0 + length - 1, body)

    # Capot : arêtes et reflet.
    mid = x0 + width / 2
    rect.(mid - 1, at.(0.04), mid - 1, at.(0.26), shade(body, 35))
    rect.(mid, at.(0.04), mid, at.(0.26), shade(body, 18))
    rect.(x0 + 2, at.(0.06), x0 + 2, at.(0.26), shade(body, -14))
    rect.(x1 - 2, at.(0.06), x1 - 2, at.(0.26), shade(body, -14))

    # Pare-brise (plus large en bas), toit, vitres latérales, lunette arrière.
    rect.(x0 + 2, at.(0.30), x1 - 2, at.(0.42), glass)
    rect.(x0 + 3, at.(0.31), x0 + 4, at.(0.33), shine)
    rect.(x0 + 3, at.(0.34), x0 + 3, at.(0.36), shine)
    rect.(x0 + 1, at.(0.42), x1 - 1, at.(0.72), shade(body, -16))
    rect.(x0 + 3, at.(0.43), x1 - 3, at.(0.43), shade(body, 12))
    rect.(x0 + 1, at.(0.44), x0 + 1, at.(0.70), glass) # vitres latérales
    rect.(x1 - 1, at.(0.44), x1 - 1, at.(0.70), glass)
    rect.(x0 + 2, at.(0.72), x1 - 2, at.(0.80), glass)
    rect.(x0 + 3, at.(0.73), x0 + 4, at.(0.74), shine)
    # Coffre : ligne d'ouverture.
    rect.(x0 + 2, at.(0.86), x1 - 2, at.(0.86), shade(body, -20))

    # Rétroviseurs.
    rect.(x0 - 2, at.(0.31), x0 - 1, at.(0.33), body)
    rect.(x1 + 1, at.(0.31), x1 + 2, at.(0.33), body)

    outline(c, [18, 18, 20, 255])
    c
  end

  VAN_COLORS = [
    [228, 228, 222, 255], # blanc
    [206, 190, 150, 255], # beige
    [56, 96, 160, 255],   # bleu
    [176, 50, 44, 255]    # rouge
  ].freeze

  # Texture du modèle 3D d'une camionnette "porteur" (64 x 64) : cabine de
  # la couleur du véhicule, caisson de chargement blanc. Renvoie [canvas, zones].
  def van_atlas(body)
    c = Canvas.new(CAR_ATLAS, CAR_ATLAS, [0, 0, 0, 255])
    rect = ->(ax, ay, bx, by, col) { (ax..bx).each { |x| (ay..by).each { |y| c.set(x, y, col) } } }
    glass = [70, 100, 132, 255]
    shine = [130, 165, 195, 255]
    dark  = shade(body, -DETAIL_SHADE) # détails (portières) : plus doux que le contour
    tire  = [24, 24, 26, 255]
    box   = [230, 230, 226, 255] # caisson blanc
    frame = [206, 206, 200, 255]
    arch  = [22, 22, 24, 255]
    zones = {}

    # Caisson, flanc (28 x 17) : panneau blanc dans un cadre en relief.
    zones[:box_side] = [0, 0, 28, 17]
    rect.(0, 0, 27, 16, box)
    rect.(0, 0, 27, 0, shade(box, 15))
    rect.(0, 1, 27, 1, frame)
    rect.(0, 15, 27, 16, frame)
    rect.(0, 1, 0, 16, frame)
    rect.(27, 1, 27, 16, frame)
    rect.(2, 3, 25, 3, shade(box, -8)) # léger creux sous le cadre

    # Caisson, arrière (22 x 17) : deux portes, poignées, petits feux en bas.
    zones[:box_back] = [30, 0, 22, 17]
    rect.(30, 0, 51, 16, box)
    rect.(30, 0, 51, 0, frame)
    rect.(40, 1, 41, 15, frame)                       # jointure des portes
    [[31, 5], [31, 11], [50, 5], [50, 11]].each { |x, y| c.set(x, y, [120, 120, 124, 255]) } # charnières
    rect.(38, 8, 39, 9, [90, 90, 96, 255])            # poignées
    rect.(42, 8, 43, 9, [90, 90, 96, 255])
    rect.(30, 14, 32, 15, [200, 30, 30, 255])         # feux
    rect.(49, 14, 51, 15, [200, 30, 30, 255])
    rect.(30, 16, 51, 16, [40, 40, 44, 255])

    # Caisson, dessus (22 x 28) : nervures.
    zones[:box_top] = [0, 18, 22, 28]
    rect.(0, 18, 21, 45, box)
    (20..44).step(4) { |y| rect.(1, y, 20, y, frame) }

    # Cabine, flanc (22 x 18) : u = de l'avant (0) à l'arrière (21),
    # v = du haut (0) au bas (17). Vitre de portière, portière, passage de roue.
    zones[:cab_side] = [24, 19, 22, 18]
    ox = 24
    oy = 19
    rect.(ox, oy, ox + 21, oy + 17, body)
    rect.(ox + 10, oy + 5, ox + 18, oy + 10, glass)   # vitre de la portière
    rect.(ox + 11, oy + 6, ox + 12, oy + 6, shine)
    rect.(ox + 19, oy + 4, ox + 19, oy + 15, dark)    # arrière de la portière
    rect.(ox + 8, oy + 11, ox + 8, oy + 15, dark)     # avant de la portière
    rect.(ox + 16, oy + 12, ox + 17, oy + 12, [40, 40, 44, 255]) # poignée
    rect.(ox, oy + 16, ox + 21, oy + 17, shade(body, -25)) # marchepied
    rect.(ox + 6, oy + 13, ox + 16, oy + 17, arch)    # passage de roue avant
    rect.(ox + 7, oy + 12, ox + 15, oy + 12, arch)

    # Pare-brise (21 x 8), montants.
    zones[:glass] = [24, 38, 21, 8]
    rect.(24, 38, 44, 45, glass)
    [24, 44].each { |x| rect.(x, 38, x, 45, body) }
    rect.(24, 38, 44, 38, body)
    (0..4).each { |i| c.set(28 + i, 44 - i, shine) }

    # Avant (21 x 7) : calandre, phares, feux orange sur les côtés, pare-chocs.
    zones[:front] = [24, 47, 21, 7]
    rect.(24, 47, 44, 53, body)
    rect.(24, 48, 24, 51, [240, 150, 40, 255])
    rect.(44, 48, 44, 51, [240, 150, 40, 255])
    rect.(26, 48, 28, 50, [252, 244, 190, 255])
    rect.(40, 48, 42, 50, [252, 244, 190, 255])
    rect.(30, 48, 38, 51, [30, 30, 34, 255])
    (31..37).step(2) { |x| rect.(x, 48, x, 51, [70, 70, 76, 255]) }
    rect.(24, 53, 44, 53, [60, 60, 64, 255])

    # Petits aplats de couleur unie : tôle de la cabine, châssis, réservoir.
    zones[:cab_plain] = [47, 19, 2, 2]
    rect.(47, 19, 48, 20, body)
    zones[:chassis] = [47, 23, 2, 2]
    rect.(47, 23, 48, 24, [26, 26, 28, 255])
    zones[:tank] = [47, 27, 2, 2]
    rect.(47, 27, 48, 28, [176, 178, 184, 255])
    zones[:box_plain] = [47, 31, 2, 2]
    rect.(47, 31, 48, 32, box)

    # Roue : flanc (8 x 8) et bande de roulement (4 x 8).
    zones[:rim] = [0, 48, 8, 8]
    rect.(0, 48, 7, 55, tire)
    rect.(2, 50, 5, 53, [196, 198, 204, 255])
    rect.(1, 51, 6, 52, [196, 198, 204, 255])
    rect.(3, 49, 4, 54, [196, 198, 204, 255])
    rect.(3, 51, 4, 52, [60, 62, 66, 255])
    zones[:tread] = [10, 48, 4, 8]
    rect.(10, 48, 13, 55, tire)
    (48..55).step(2) { |y| rect.(10, y, 13, y, [40, 40, 44, 255]) }

    frame_zones(c, zones, body, box)
    [c, zones]
  end

  # Texture du modèle 3D d'une voiture (64 x 64) : le dessin vu de haut
  # (pour le capot, le coffre et le toit) + de petits panneaux pixel-art
  # pour les flancs, l'avant, l'arrière, les vitres et les roues.
  # Renvoie [canvas, zones] ; zones : nom => [x, y, largeur, hauteur].
  CAR_ATLAS = 64

  def car_atlas(body, width, length)
    c = Canvas.new(CAR_ATLAS, CAR_ATLAS, [0, 0, 0, 255])
    top = car_canvas(body, width, length)
    top.rows.times { |y| top.columns.times { |x| c.set(x, y, top.get(x, y)) } }

    glass = [70, 100, 132, 255]
    shine = [130, 165, 195, 255]
    dark  = shade(body, -DETAIL_SHADE) # détails (portières) : plus doux que le contour
    rect = ->(ax, ay, bx, by, col) { (ax..bx).each { |x| (ay..by).each { |y| c.set(x, y, col) } } }
    zones = { top: [CAR_PAD, 1, width, length] }
    ox = 28 # les panneaux commencent à droite du dessin vu de haut

    # Flanc (36 x 7) : carrosserie, ligne de portières, bas de caisse sombre.
    zones[:side] = [ox, 0, 36, 7]
    rect.(ox, 0, ox + 35, 6, body)
    rect.(ox, 0, ox + 35, 0, shade(body, 25))     # arête claire en haut
    rect.(ox, 6, ox + 35, 6, dark)                # bas de caisse
    [ox + 14, ox + 23].each { |x| rect.(x, 1, x, 5, dark) } # portières
    rect.(ox + 17, 2, ox + 18, 2, shade(body, 50))          # poignée
    # passages de roue (arrondis) au-dessus des roues avant et arrière
    [8, 28].each do |cx|
      rect.(ox + cx - 3, 4, ox + cx + 3, 6, [22, 22, 24, 255])
      rect.(ox + cx - 2, 3, ox + cx + 2, 3, [22, 22, 24, 255])
    end

    # Vitres latérales (20 x 6) : montants couleur carrosserie.
    zones[:cabin_side] = [ox, 8, 20, 6]
    rect.(ox, 8, ox + 19, 13, glass)
    rect.(ox, 8, ox + 19, 8, body)                # bord du toit
    [ox, ox + 10, ox + 19].each { |x| rect.(x, 8, x, 13, body) } # montants
    rect.(ox + 2, 10, ox + 4, 10, shine)

    # Avant (20 x 7) : phares, calandre, pare-chocs.
    zones[:front] = [ox, 15, 20, 7]
    rect.(ox, 15, ox + 19, 21, body)
    rect.(ox + 1, 17, ox + 3, 18, [252, 244, 190, 255])
    rect.(ox + 16, 17, ox + 18, 18, [252, 244, 190, 255])
    rect.(ox + 6, 17, ox + 13, 19, [30, 30, 34, 255])
    rect.(ox, 21, ox + 19, 21, [60, 60, 64, 255])

    # Arrière (20 x 7) : feux rouges, plaque, pare-chocs.
    zones[:back] = [ox, 23, 20, 7]
    rect.(ox, 23, ox + 19, 29, body)
    rect.(ox + 1, 25, ox + 4, 26, [200, 30, 30, 255])
    rect.(ox + 15, 25, ox + 18, 26, [200, 30, 30, 255])
    rect.(ox + 7, 26, ox + 12, 27, [230, 226, 200, 255])
    rect.(ox, 29, ox + 19, 29, [60, 60, 64, 255])

    # Pare-brise / lunette (18 x 6) : verre avec un reflet.
    zones[:glass] = [ox, 31, 18, 6]
    rect.(ox, 31, ox + 17, 36, glass)
    rect.(ox, 31, ox + 17, 31, body)                 # bord du toit
    [ox, ox + 17].each { |x| rect.(x, 31, x, 36, body) } # montants
    (0..3).each { |i| c.set(ox + 3 + i, 35 - i, shine) }

    # Roue (7 x 6) : pneu sombre, jante plus claire.
    # Flanc de roue (8 x 8) : pneu sombre, jante grise à 4 rayons, moyeu.
    zones[:rim] = [ox, 38, 8, 8]
    tire = [24, 24, 26, 255]
    rim = [150, 152, 158, 255]
    rect.(ox, 38, ox + 7, 45, tire)
    rect.(ox + 2, 40, ox + 5, 43, rim)
    rect.(ox + 1, 41, ox + 6, 42, rim)
    rect.(ox + 3, 39, ox + 4, 44, rim)
    rect.(ox + 3, 41, ox + 4, 42, [90, 92, 98, 255])            # moyeu
    [[ox + 2, 40], [ox + 5, 40], [ox + 2, 43], [ox + 5, 43]].each { |x, y| c.set(x, y, [110, 112, 118, 255]) }

    # Bande de roulement (4 x 8) : rainures du pneu.
    zones[:tread] = [ox + 9, 38, 4, 8]
    rect.(ox + 9, 38, ox + 12, 45, tire)
    (38..45).step(2) { |y| rect.(ox + 9, y, ox + 12, y, [40, 40, 44, 255]) }

    frame_zones(c, zones, body)
    [c, zones]
  end

  # Trait au bord des panneaux d'un véhicule, dans la teinte de la
  # carrosserie en plus sombre (le caisson blanc d'une camionnette : gris).
  # Pas sur le dessus (déjà détouré), les roues ni les aplats.
  NO_FRAME = %i[top rim tread cab_plain chassis tank box_plain].freeze
  EDGE_SHADE = 58   # contour = teinte assombrie d'autant
  DETAIL_SHADE = 24 # traits intérieurs (portières...) : nettement plus doux
  BOX_ZONES = %i[box_side box_back box_top].freeze

  SOFT_SHADE = 32   # plis intérieurs (capot / flanc, vitres...) : contour adouci
  # Bords de chaque panneau qui forment la silhouette du véhicule (trait
  # fort) ; les autres sont des plis entre deux faces (trait adouci).
  SILHOUETTE = {
    side: %i[left right bottom], cabin_side: %i[top], front: %i[left right bottom],
    back: %i[left right bottom], glass: [],
    box_side: %i[left right top], box_back: %i[left right top], box_top: %i[left right top bottom],
    cab_side: %i[left bottom]
  }.freeze

  def frame_zones(c, zones, body, box = nil)
    zones.each do |name, (x, y, w, h)|
      next if NO_FRAME.include?(name)

      base = box && BOX_ZONES.include?(name) ? box : body
      strong = SILHOUETTE.fetch(name, %i[left right top bottom])
      col = ->(side) { shade(base, strong.include?(side) ? -EDGE_SHADE : -SOFT_SHADE) }
      top = col.(:top)
      bottom = col.(:bottom)
      (x...x + w).each { |i| c.set(i, y, top); c.set(i, y + h - 1, bottom) }
      left = col.(:left)
      right = col.(:right)
      (y + 1...y + h - 1).each { |j| c.set(x, j, left); c.set(x + w - 1, j, right) }
    end
  end
end
