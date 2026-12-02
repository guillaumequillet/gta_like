# Bâtiments : toits, façades étage par étage, stores, équipements de toit.
module Textures
  module_function

  ROOF_COLORS = {
    concrete: [146, 146, 142, 255],
    tar:      [84, 82, 80, 255],
    brick:    [150, 84, 64, 255],
    beige:    [194, 174, 138, 255],
    slate:    [92, 106, 128, 255],
    copper:   [92, 138, 118, 255],
    hospital: [176, 178, 180, 255],
    market:   [150, 152, 156, 255],
    kiosk:    [200, 200, 196, 255]
  }.freeze

  # Une tuile de toit. edges = côtés qui touchent le bord du bâtiment
  # (ils reçoivent un muret : contour sombre + arête claire).
  def roof(style, seed, edges)
    rng = Random.new(seed)
    base = ROOF_COLORS.fetch(style)
    c = Canvas.new(T, T)
    noise(c, rng, [base, shade(base, -6), shade(base, 6), shade(base, -10)])

    light = shade(base, 40)
    dark  = shade(base, -60)
    T.times do |i|
      c.set(i, 1, light) if edges.include?(:top)
      c.set(1, i, light) if edges.include?(:left)
      c.set(i, T - 2, shade(base, -25)) if edges.include?(:bottom)
      c.set(T - 2, i, shade(base, -25)) if edges.include?(:right)
    end
    T.times do |i|
      c.set(i, 0, dark) if edges.include?(:top)
      c.set(0, i, dark) if edges.include?(:left)
      c.set(i, T - 1, dark) if edges.include?(:bottom)
      c.set(T - 1, i, dark) if edges.include?(:right)
    end
    c.to_image
  end

  FLOOR = 24 # hauteur d'un étage, en pixels monde (personnage : 15, porte : 18)

  FACADE_COLORS = {
    concrete: [168, 166, 158, 255],
    tar:      [116, 106, 96, 255],
    brick:    [146, 70, 50, 255],
    beige:    [212, 192, 152, 255],
    slate:    [112, 122, 138, 255],
    copper:   [176, 166, 146, 255],
    hospital: [222, 224, 220, 255],
    market:   [196, 190, 176, 255],
    kiosk:    [226, 226, 220, 255]
  }.freeze

  # Fenêtres de chaque style : plages horizontales [x0, x1] et verticale [y0, y1]
  # (y = 0 en haut de l'étage, FLOOR - 1 au sol).
  WINDOW_LAYOUTS = {
    concrete: [[[1, 14]], [7, 16]],          # bandeau vitré
    tar:      [[[3, 12]], [5, 11]],          # fenêtres hautes d'entrepôt
    brick:    [[[2, 6], [9, 13]], [5, 18]],  # deux fenêtres hautes et étroites
    beige:    [[[3, 12]], [6, 17]],          # une fenêtre avec rebord
    slate:    [[[0, 15]], [2, 21]],          # mur-rideau de bureaux
    copper:   [[[2, 6], [9, 13]], [7, 17]],
    hospital: [[[1, 14]], [7, 15]],          # bandeaux vitrés réguliers
    market:   [[[1, 14]], [7, 16]],
    kiosk:    [[[1, 14]], [7, 16]]
  }.freeze

  # Un étage de façade (16 x FLOOR), vu de face.
  # kind : :window (étage), :shop (vitrine + store) ou :door (rez-de-chaussée)
  def facade(style, seed, kind = :window)
    rng = Random.new(seed)
    base = FACADE_COLORS.fetch(style)
    c = Canvas.new(T, FLOOR)
    rect = ->(x0, y0, x1, y1, col) { (x0..x1).each { |x| (y0..y1).each { |y| c.set(x, y, col) } } }
    FLOOR.times do |y|
      T.times { |x| c.set(x, y, rng.rand < 0.7 ? base : shade(base, [-6, 5, -10].sample(random: rng))) }
    end
    T.times { |x| c.set(x, 0, shade(base, -28)); c.set(x, 1, shade(base, -12)) } # dalle entre deux étages

    frame = shade(base, -45)
    case kind
    when :blank # pan de mur plein
      nil
    when :pipe # mur plein avec gouttière
      FLOOR.times { |y| c.set(12, y, [96, 98, 100, 255]); c.set(13, y, [70, 72, 74, 255]) }
      [6, 18].each { |y| c.set(11, y, [70, 72, 74, 255]) } # colliers de fixation
    when :pilaster # mur plein avec pilastre en relief
      FLOOR.times do |y|
        # (relief discret : trop clair, le beige passerait pour une lumière la nuit)
        c.set(6, y, shade(base, 12))
        (7..8).each { |x| c.set(x, y, shade(base, 5)) }
        c.set(9, y, shade(base, -22))
      end
    when :shop # (le store est en volume : voir Textures.awning)
      T.times { |x| c.set(x, 3, shade(base, -30)) } # fixation du store
      window(c, rng, 1, 14, 7, 21, frame, lit_chance: 0.6)
      rect.(0, 22, 15, 23, shade(base, -18)) # soubassement
    when :door
      rect.(3, 4, 12, 4, shade(base, 18))            # linteau
      rect.(3, 5, 12, 23, frame)                     # encadrement
      wood = [[86, 56, 34, 255], [60, 70, 84, 255], [96, 40, 36, 255], [52, 74, 56, 255]].sample(random: rng)
      rect.(4, 6, 11, 23, wood)                      # porte : 8 x 18
      window(c, rng, 5, 10, 7, 12, wood, lit_chance: 0.3) # imposte vitrée
      rect.(5, 15, 10, 15, shade(wood, -20))         # panneau
      rect.(5, 19, 10, 19, shade(wood, -20))
      c.set(10, 17, [210, 180, 80, 255])             # poignée
      c.set(10, 16, [160, 130, 60, 255])
      rect.(2, 23, 13, 23, shade(base, -25))         # seuil
    else
      xs, (y0, y1) = WINDOW_LAYOUTS.fetch(style)
      xs.each { |x0, x1| window(c, rng, x0, x1, y0, y1, frame) }
      if style == :beige # rebord sous la fenêtre
        (2..13).each { |x| c.set(x, y1 + 1, [230, 222, 205, 255]) }
      end
      if style == :brick # linteaux clairs au-dessus des fenêtres
        xs.each { |x0, x1| (x0..x1).each { |x| c.set(x, y0 - 1, [196, 170, 140, 255]) } }
      end
      if style == :slate # montants du mur-rideau
        [5, 10].each { |x| (y0..y1).each { |y| c.set(x, y, frame) } }
      end
    end
    c.to_image # tileable : pas de joint entre deux morceaux
  end

  AWNING_COLORS = [[190, 50, 50, 255], [40, 110, 160, 255], [60, 140, 70, 255], [200, 150, 40, 255]].freeze
  AWNING_WHITE = [235, 235, 230, 255].freeze

  # Toile de store (16 x 7) : rayures de 2 pixels, plus sombre vers le bas
  # (le haut est contre le mur).
  def awning(color)
    c = Canvas.new(T, 7)
    7.times do |y|
      T.times do |x|
        col = (x / 2).even? ? color : AWNING_WHITE
        c.set(x, y, shade(col, -4 * y))
      end
    end
    c.to_image
  end

  # Bord avant du store (16 x 3) : simple bande rayée, un peu plus sombre.
  def awning_edge(color)
    c = Canvas.new(T, 3)
    3.times { |y| T.times { |x| c.set(x, y, shade((x / 2).even? ? color : AWNING_WHITE, -30)) } }
    c.to_image
  end

  # Reliefs d'un étage de façade (en pixels de la texture 16 x FLOOR) :
  # [x0, x1, y0, y1, avancée (px), couleur]. Encadrements des fenêtres et des
  # portes, appuis de fenêtre plus saillants. Le mur-rideau (:slate) reste plat.
  def facade_reliefs(style, kind)
    base = FACADE_COLORS.fetch(style)
    frame = shade(base, -45)
    sill = style == :beige ? [230, 222, 205, 255] : shade(base, 18)
    lintel = style == :brick ? [196, 170, 140, 255] : frame
    case kind
    when :window
      return [] if style == :slate

      xs, (y0, y1) = WINDOW_LAYOUTS.fetch(style)
      xs.flat_map { |x0, x1| window_reliefs(x0, x1, y0, y1, frame, lintel, sill) }
    when :shop
      window_reliefs(1, 14, 7, 21, frame, frame, nil)
    when :door
      [[3, 12, 4, 4, 1.2, shade(base, 18)], # linteau
       [3, 3, 5, 23, 0.8, frame], [12, 12, 5, 23, 0.8, frame]] # montants
    else
      []
    end
  end

  def window_reliefs(x0, x1, y0, y1, frame, lintel, sill)
    list = [[x0, x1, y0, y0, 0.8, lintel],                       # haut
            [x0, x0, y0 + 1, y1 - 1, 0.6, frame], [x1, x1, y0 + 1, y1 - 1, 0.6, frame]] # côtés
    list << if sill
              [x0 - 1, x1 + 1, y1, y1, 1.6, sill]                 # appui, plus saillant
            else
              [x0, x1, y1, y1, 0.8, frame]
            end
    list
  end

  # Une fenêtre : cadre sombre, vitre sombre / reflet / allumée, croisillons
  # sur les grandes fenêtres.
  def window(c, rng, x0, x1, y0, y1, frame, lit_chance: 0.12)
    r = rng.rand
    glass = if r < lit_chance then [236, 212, 128, 255]
            elsif r < lit_chance + 0.35 then [96, 136, 170, 255]
            else [48, 66, 90, 255]
            end
    (x0..x1).each do |x|
      (y0..y1).each do |y|
        edge = x == x0 || x == x1 || y == y0 || y == y1
        c.set(x, y, edge ? frame : glass)
      end
    end
    # croisillons : traverse aux deux cinquièmes, meneau au milieu si large
    (x0..x1).each { |x| c.set(x, y0 + ((y1 - y0) * 0.4).round, frame) } if y1 - y0 >= 9
    (y0..y1).each { |y| c.set(x0 + (x1 - x0) / 2, y, frame) } if x1 - x0 >= 9 && x1 - x0 < 15
    # reflet en diagonale
    if x1 - x0 > 3 && y1 - y0 > 3
      c.set(x0 + 1, y0 + 2, shade(glass, 50))
      c.set(x0 + 2, y0 + 1, shade(glass, 50))
    end
  end

  # Dessus d'un équipement de toit (w x h pixels), vu d'en haut.
  def prop_top(kind, w, h, base)
    c = Canvas.new(w, h)
    rect = ->(ax, ay, bx, by, col) { (ax..bx).each { |x| (ay..by).each { |y| c.set(x, y, col) } } }
    rect.(0, 0, w - 1, h - 1, base)
    case kind
    when :ac # climatiseur : grille + ventilateur
      r = [w, h].min / 2.0 - 1
      fill_ellipse(c, r, h / 2.0 - 0.5, r, r, [54, 56, 60, 255])
      c.set(r.round, (h / 2.0).floor, shade(base, -20))
      ((r * 2 + 2).round...w - 1).each { |x| (1...h - 1).each { |y| c.set(x, y, shade(base, -35)) if y.odd? } }
    when :vent # aération : lamelles
      (1...h - 1).each { |y| (1...w - 1).each { |x| c.set(x, y, y.even? ? shade(base, -50) : shade(base, 15)) } }
    when :chimney # cheminée : conduit noir au centre
      rect.(2, 2, w - 3, h - 3, [24, 20, 20, 255])
    when :stairs # cage d'escalier : dalle avec rebord et petite aération
      (0...w).each { |x| c.set(x, 1, shade(base, 25)) }
      (0...h).each { |y| c.set(1, y, shade(base, 25)) }
      rect.(w - 6, h - 6, w - 4, h - 4, [70, 72, 76, 255])
    when :tank # réservoir d'eau : couvercle rond
      fill_ellipse(c, w / 2.0 - 0.5, h / 2.0 - 0.5, w / 2.0 - 1, h / 2.0 - 1, shade(base, 25))
      fill_ellipse(c, w / 2.0 - 0.5, h / 2.0 - 0.5, 1.5, 1.5, shade(base, -30))
    end
    # contour légèrement plus sombre
    w.times { |x| c.set(x, 0, shade(base, -40)); c.set(x, h - 1, shade(base, -40)) }
    h.times { |y| c.set(0, y, shade(base, -40)); c.set(w - 1, y, shade(base, -40)) }
    c.to_image
  end
end
