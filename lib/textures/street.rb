# Mobilier urbain : arbres, bancs, feux, lampadaires, panneaux, téléphones publics.
module Textures
  module_function

  # Feuillage d'arbre en pixel art (26 x 24), dessiné de face : un gros nuage
  # de touffes rondes, éclairé du haut-gauche (4 tons), au bord découpé et
  # cerné de sombre. Affiché toujours face à la caméra.
  CROWN_W = 26
  CROWN_H = 24
  CROWN_PALETTES = [
    [[30, 70, 38], [48, 102, 48], [74, 136, 60], [120, 176, 82]],   # vert franc
    [[26, 66, 52], [40, 98, 64], [66, 130, 80], [110, 166, 104]],   # vert bleuté
    [[48, 78, 32], [72, 112, 42], [104, 146, 56], [154, 186, 86]]   # vert jaune
  ].freeze

  def tree_crown(seed)
    rng = Random.new(seed)
    pal = CROWN_PALETTES[seed % CROWN_PALETTES.size]
    w = CROWN_W
    h = CROWN_H
    cx = w / 2.0
    cy = h / 2.0 + 0.5
    c = Canvas.new(w, h)
    # touffes : une grosse au centre, d'autres sur le pourtour (en relief)
    blobs = [[cx, cy, 8.5, 0.0]]
    n = rng.rand(7..9)
    n.times do |i|
      a = (i + rng.rand(-0.3..0.3)) * 2 * Math::PI / n
      r = rng.rand(4.2..5.6)
      d = 11.2 - r
      blobs << [cx + Math.cos(a) * d, cy + Math.sin(a) * d * 0.9, r, 3.0 + Math.sin(a) * 1.5]
    end
    rng.rand(2..3).times do # quelques touffes devant, à l'intérieur
      blobs << [cx + rng.rand(-5.0..5.0), cy + rng.rand(-4.0..5.0), rng.rand(3.5..4.5), 7.0]
    end
    lx, ly, lz = -0.5, -0.7, 0.55
    ln = Math.sqrt(lx * lx + ly * ly + lz * lz)
    h.times do |y|
      w.times do |x|
        px = x + 0.5
        py = y + 0.5
        best = nil
        blobs.each do |bx, by, r, lift|
          d2 = (px - bx)**2 + (py - by)**2
          next if d2 > r * r

          z = Math.sqrt(r * r - d2) + lift
          best = [z, bx, by, r] if best.nil? || z > best[0]
        end
        next unless best

        _, bx, by, r = best
        nx = (px - bx) / r
        ny = (py - by) / r
        nz = Math.sqrt([1 - nx * nx - ny * ny, 0].max)
        light = (nx * lx + ny * ly + nz * lz) / ln
        light -= (py - cy) / h * 0.5            # le bas du feuillage est dans l'ombre
        light += rng.rand(-0.14..0.14)          # grain des feuilles
        tone = if light < 0.05 then 0
               elsif light < 0.4 then 1
               elsif light < 0.72 then 2
               else 3
               end
        c.set(x, y, [*pal[tone], 255])
      end
    end
    # bord découpé : quelques pixels du contour enlevés (effet de feuilles)
    edge = []
    h.times do |y|
      w.times do |x|
        next if c.get(x, y)[3].zero?

        out = [[1, 0], [-1, 0], [0, 1], [0, -1]].any? do |dx, dy|
          nx = x + dx
          ny = y + dy
          nx.negative? || ny.negative? || nx >= w || ny >= h || c.get(nx, ny)[3].zero?
        end
        edge << [x, y] if out
      end
    end
    edge.each { |x, y| c.set(x, y, [0, 0, 0, 0]) if rng.rand < 0.3 }
    c
  end

  TREE_W = CROWN_W
  TREE_H = 36 # feuillage + tronc

  # Fosse d'arbre sur le trottoir (w x h), vue de dessus : joint sombre, puis
  # bordure de béton claire (avec son ombre côté intérieur, l'herbe est en
  # contrebas), herbe dedans et un peu de terre au pied du tronc.
  def tree_pit(w, h, seed)
    rng = Random.new(seed)
    c = Canvas.new(w, h)
    joint  = [122, 119, 112, 255]
    border = [210, 207, 199, 255]
    edge   = [96, 94, 88, 255]
    earth  = [[104, 78, 52, 255], [92, 68, 46, 255]]
    h.times do |y|
      w.times do |x|
        d = [x, y, w - 1 - x, h - 1 - y].min # distance au bord
        col = if d.zero? then joint
              elsif d == 1 then border
              elsif d == 2 && (x == 2 || y == 2) then edge # ombre de la bordure
              elsif Math.hypot(x - (w - 1) / 2.0, y - (h - 1) / 2.0) < 2.6 + rng.rand
                earth.sample(random: rng)
              else GRASS[rng.rand < 0.6 ? 0 : rng.rand(GRASS.size)]
              end
        c.set(x, y, col)
      end
    end
    Gosu::Image.new(c, retro: true)
  end

  # Arbre entier en une image (26 x 36) : tronc avec racines et départs de
  # branches, feuillage par-dessus, contour sombre autour du tout.
  def tree_sprite(seed)
    rng = Random.new(seed * 7 + 1)
    crown = tree_crown(seed)
    pal = CROWN_PALETTES[seed % CROWN_PALETTES.size]
    c = Canvas.new(TREE_W, TREE_H)
    light = [128, 94, 60, 255]
    mid = [100, 70, 44, 255]
    dark = [72, 50, 32, 255]
    (16...TREE_H).each do |y|
      flare = y >= TREE_H - 3 ? TREE_H - 3 - y : 0 # racines : plus large en bas
      x0 = 11 + flare
      x1 = 14 - flare
      (x0..x1).each do |x|
        col = if x == x0 then light elsif x == x1 then dark else mid end
        col = dark if rng.rand < 0.12 # nœuds de l'écorce
        c.set(x, y, col)
      end
    end
    # départs de branches sous le feuillage
    [[10, 21], [9, 20], [8, 19], [15, 20], [16, 19], [17, 18]].each { |x, y| c.set(x, y, mid) }
    # feuillage par-dessus
    CROWN_H.times do |y|
      CROWN_W.times do |x|
        px = crown.get(x, y)
        c.set(x, y, px) if px[3].positive?
      end
    end
    outline(c, [*pal[0].map { |v| (v * 0.55).round }, 255])
    Gosu::Image.new(c, retro: true)
  end

  # Banc "carré" : des pavés tout simples, avec des planches dessinées.
  BENCH_WOOD = [[96, 62, 36], [150, 100, 58], [180, 126, 74]].freeze # joint, bois, arête claire

  # Planches vues de face (w x h) : bandes de 2 pixels séparées par un joint.
  def bench_planks(w, h)
    c = Canvas.new(w, h)
    seam, wood, light = BENCH_WOOD.map { |rgb| [*rgb, 255] }
    rng = Random.new(w * 13 + h)
    h.times do |y|
      w.times do |x|
        col = case y % 3
              when 0 then light
              when 1 then wood
              else seam
              end
        col = shade(col, -12) if col.equal?(wood) && rng.rand < 0.2 # veinure
        c.set(x, y, col)
      end
    end
    Gosu::Image.new(c, retro: true)
  end

  def bench_parts = { seat: bench_planks(16, 5), back: bench_planks(16, 6) }

  LIGHT_COLORS = {
    red:    [[255, 64, 50], [70, 18, 16]],    # [allumé, éteint]
    yellow: [[255, 206, 60], [72, 60, 18]],
    green:  [[80, 255, 120], [18, 64, 30]]
  }.freeze

  # Face d'un feu tricolore (5 x 10) : rouge en haut, vert en bas.
  def light_face(state)
    c = Canvas.new(5, 10)
    10.times { |y| 5.times { |x| c.set(x, y, [30, 30, 32, 255]) } }
    %i[red yellow green].each_with_index do |s, i|
      on, off = LIGHT_COLORS[s]
      col = s == state ? on : off
      y0 = 1 + i * 3
      (1..3).each { |x| (y0..y0 + 1).each { |y| c.set(x, y, [*col, 255]) } }
    end
    Gosu::Image.new(c, retro: true)
  end

  # Dessus d'un feu : couvercle sombre, sans lumière (face_side et state
  # gardés pour l'appel, l'image est la même partout).
  def light_top(face_side, _state)
    w, h = %i[north south].include?(face_side) ? [5, 4] : [4, 5]
    c = Canvas.new(w, h)
    h.times { |y| w.times { |x| c.set(x, y, [46, 48, 50, 255]) } }
    Gosu::Image.new(c, retro: true)
  end

  # Tête de lampadaire, vue de dessus, orientée vers le HAUT (vers la route).
  def lamp_head
    c = Canvas.new(6, 9)
    (1..4).each { |x| (1..7).each { |y| c.set(x, y, [120, 124, 130, 255]) } }
    (2..3).each { |x| (2..6).each { |y| c.set(x, y, [160, 164, 170, 255]) } }
    c.set(2, 1, [250, 236, 170, 255]) # un reflet de l'ampoule
    c.set(3, 1, [250, 236, 170, 255])
    outline(c, [40, 42, 46, 255])
    Gosu::Image.new(c, retro: true)
  end

  # Côté de la plaque : le STOP est plus grand (pour écrire "STOP").
  def sign_size(kind) = kind == :stop ? 15 : 10

  # Plaque d'un panneau (contour compris), vue de face ou de dos (gris).
  # kind : :stop, :crossing (passage piétons), :limit50
  def sign_plate(kind, side)
    n = sign_size(kind)
    c = Canvas.new(n + 2, n + 2)
    shape = sign_shape(kind)
    if side == :front
      sign_face(c, kind, shape)
    else # dos : métal gris, fixation au milieu
      shape.each { |x, y| c.set(x + 1, y + 1, [132, 136, 142, 255]) }
      cx = (n + 2) / 2
      (n / 3..n - n / 3).each { |y| c.set(cx - 1, y, [96, 100, 106, 255]); c.set(cx, y, [96, 100, 106, 255]) }
    end
    outline(c, [20, 20, 24, 255])
    Gosu::Image.new(c, retro: true)
  end

  # Pixels (x, y) de la plaque selon sa forme.
  def sign_shape(kind)
    n = sign_size(kind)
    all = (0...n).to_a.product((0...n).to_a)
    m = n - 1
    case kind
    when :stop # octogone : coins coupés
      all.reject { |x, y| [x, m - x].min + [y, m - y].min < 4 }
    when :limit50 # disque
      all.select { |x, y| (x - m / 2.0)**2 + (y - m / 2.0)**2 <= (n / 2.0)**2 + 0.5 }
    else
      all
    end
  end

  def sign_face(c, kind, shape)
    white = [236, 236, 230, 255]
    black = [24, 24, 26, 255]
    put = ->(x, y, col) { c.set(x + 1, y + 1, col) }
    case kind
    when :stop
      red = [186, 34, 34, 255]
      shape.each { |x, y| put.(x, y, red) }
      letters = {
        "S" => ["XXX", "X..", "XXX", "..X", "XXX"], "T" => ["XXX", ".X.", ".X.", ".X.", ".X."],
        "O" => ["XXX", "X.X", "X.X", "X.X", "XXX"], "P" => ["XXX", "X.X", "XXX", "X..", "X.."]
      }
      "STOP".each_char.with_index do |ch, i| # 4 lettres de 3 pixels, 1 pixel d'écart
        letters[ch].each_with_index do |row, dy|
          row.each_char.with_index { |px, dx| put.(i * 4 + dx, 5 + dy, white) if px == "X" }
        end
      end
    when :crossing
      blue = [40, 92, 180, 255]
      shape.each { |x, y| put.(x, y, blue) }
      (2..8).each { |y| (5 - (y - 2) / 2..4 + (y - 2) / 2 + 1).each { |x| put.(x, y, white) } } # triangle
      [[5, 4], [4, 5], [5, 5], [5, 6], [4, 7], [6, 7]].each { |x, y| put.(x, y, black) } # piéton
      (1..8).each { |x| put.(x, 8, black) if x.even? } # bandes du passage
    when :limit50
      red = [200, 36, 36, 255]
      shape.each { |x, y| put.(x, y, (x - 4.5)**2 + (y - 4.5)**2 > 17.0 ? red : white) } # anneau fin
      five = ["XXX", "X..", "XXX", "..X", "XXX"]
      zero = ["XXX", "X.X", "X.X", "X.X", "XXX"]
      [[five, 1], [zero, 5]].each do |digit, x0| # 3 + 1 + 3 pixels, centré
        digit.each_with_index { |row, dy| row.each_char.with_index { |ch, dx| put.(x0 + dx, 3 + dy, black) if ch == "X" } }
      end
    end
  end

  # Téléphone public : boîtier métallique sur un pied, abrité par deux
  # panneaux latéraux bleus et un petit auvent.
  PHONE_METAL = [150, 156, 164, 255].freeze
  PHONE_BLUE  = [44, 92, 168, 255].freeze

  def payphone_parts
    { front: payphone_front, hood: payphone_hood, roof: payphone_roof }
  end

  # Face avant du boîtier (8 x 10) : plaque bleue "TEL", combiné noir
  # raccroché à gauche, clavier, fente à pièces, petit écran.
  def payphone_front
    c = Canvas.new(8, 10, PHONE_METAL)
    rect = ->(x0, y0, x1, y1, col) { (x0..x1).each { |x| (y0..y1).each { |y| c.set(x, y, col) } } }
    rect.(0, 0, 7, 1, PHONE_BLUE)
    [1, 3, 5, 6].each { |x| c.set(x, 0, [236, 236, 232, 255]) }  # "TEL" stylisé
    rect.(1, 3, 2, 8, [26, 26, 30, 255])                       # combiné
    c.set(1, 2, [26, 26, 30, 255])
    c.set(2, 9, [60, 60, 66, 255])                             # cordon
    rect.(4, 3, 6, 3, [120, 170, 140, 255])                    # écran
    [[4, 5], [6, 5], [4, 7], [6, 7]].each { |x, y| c.set(x, y, [60, 62, 70, 255]) } # touches
    c.set(5, 6, [60, 62, 70, 255])
    c.set(6, 9, [40, 40, 46, 255])                             # fente à pièces
    shade_rect = shade(PHONE_METAL, -30)
    (0..7).each { |x| c.set(x, 2, shade_rect) }               # bas de la plaque
    Gosu::Image.new(c, retro: true)
  end

  # Panneau latéral (6 x 13) : bleu, liseré clair, pictogramme de combiné.
  def payphone_hood
    c = Canvas.new(6, 13, PHONE_BLUE)
    light = [236, 236, 232, 255]
    (0..5).each { |x| c.set(x, 1, shade(PHONE_BLUE, 30)) }
    [[1, 5], [2, 4], [3, 4], [4, 5], [1, 6], [4, 6]].each { |x, y| c.set(x, y, light) } # combiné
    (0..5).each { |x| c.set(x, 12, shade(PHONE_BLUE, -35)) }
    Gosu::Image.new(c, retro: true)
  end

  # Dessus de l'auvent (10 x 6).
  def payphone_roof
    c = Canvas.new(10, 6, shade(PHONE_BLUE, -10))
    (1..8).each { |x| c.set(x, 1, shade(PHONE_BLUE, 20)) }
    outline_rect(c, shade(PHONE_BLUE, -50))
    Gosu::Image.new(c, retro: true)
  end
end
