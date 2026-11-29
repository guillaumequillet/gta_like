require "gosu"

# Génération de textures pixel-art par code.
# Gosu::Image.new accepte tout objet qui répond à columns / rows / to_blob :
# c'est le rôle de Canvas.
class Canvas
  attr_reader :columns, :rows

  def initialize(width, height, color = [0, 0, 0, 0])
    @columns = width
    @rows    = height
    @pixels  = Array.new(width * height) { color }
  end

  def set(x, y, color)
    return if x < 0 || y < 0 || x >= @columns || y >= @rows

    @pixels[y * @columns + x] = color
  end

  def get(x, y)
    @pixels[y * @columns + x]
  end

  def to_blob
    @pixels.flatten.pack("C*")
  end

  # tileable: true évite les lignes parasites entre tuiles,
  # retro: true garde les pixels nets quand on agrandit.
  def to_image
    Gosu::Image.new(self, tileable: true, retro: true)
  end
end

module Textures
  module_function

  GRASS = [
    [64, 122, 52, 255],
    [72, 134, 58, 255],
    [58, 112, 48, 255],
    [80, 142, 62, 255]
  ].freeze

  # Une tuile d'herbe : bruit de verts + quelques brins plus clairs.
  def grass(seed)
    rng = Random.new(seed)
    c = Canvas.new(Config::TILE, Config::TILE)
    Config::TILE.times do |y|
      Config::TILE.times do |x|
        c.set(x, y, GRASS[rng.rand < 0.6 ? 0 : rng.rand(GRASS.size)])
      end
    end
    rng.rand(3..6).times do
      x = rng.rand(Config::TILE)
      y = rng.rand(1...Config::TILE)
      c.set(x, y, [96, 160, 72, 255])
      c.set(x, y - 1, [110, 172, 82, 255])
    end
    c.to_image
  end

  # Herbe avec de petites fleurs, pour casser la répétition.
  def flowers(seed)
    rng = Random.new(seed)
    c = Canvas.new(Config::TILE, Config::TILE)
    Config::TILE.times do |y|
      Config::TILE.times { |x| c.set(x, y, GRASS[rng.rand < 0.6 ? 0 : rng.rand(GRASS.size)]) }
    end
    petals = [[230, 220, 90, 255], [235, 235, 235, 255], [210, 90, 110, 255]]
    rng.rand(2..4).times do
      x = rng.rand(1...Config::TILE - 1)
      y = rng.rand(1...Config::TILE - 1)
      col = petals.sample(random: rng)
      [[0, -1], [-1, 0], [1, 0], [0, 1]].each { |dx, dy| c.set(x + dx, y + dy, col) }
      c.set(x, y, [240, 190, 60, 255])
    end
    c.to_image
  end

  # Palette du personnage joueur (réutilisable pour les piétons plus tard).
  PLAYER_LOOK = {
    hair:  [60, 40, 28, 255],
    skin:  [224, 172, 130, 255],
    shirt: [200, 60, 50, 255],
    pants: [50, 60, 90, 255],
    shoes: [30, 30, 30, 255]
  }.freeze

  SKINS  = [[236, 192, 160], [224, 172, 130], [198, 140, 100], [150, 100, 70], [110, 72, 50]].freeze
  HAIRS  = [[30, 24, 20], [60, 40, 28], [110, 70, 36], [196, 164, 90], [150, 150, 150], [140, 50, 30]].freeze
  SHIRTS = [[60, 110, 180], [230, 230, 220], [70, 140, 80], [230, 190, 60], [120, 70, 150],
            [40, 40, 44], [220, 120, 40], [100, 170, 190], [180, 60, 110], [150, 150, 140]].freeze
  PANTS  = [[50, 60, 90], [40, 40, 44], [110, 90, 70], [90, 90, 96], [70, 90, 60], [140, 120, 90]].freeze

  # Apparence de piéton tirée au hasard.
  def random_look(rng)
    {
      hair:  [*HAIRS.sample(random: rng), 255],
      skin:  [*SKINS.sample(random: rng), 255],
      shirt: [*SHIRTS.sample(random: rng), 255],
      pants: [*PANTS.sample(random: rng), 255],
      shoes: [30, 30, 30, 255]
    }
  end

  # Personnage étendu au sol (vu de dessus), tête vers le HAUT.
  def character_down(look)
    c = Canvas.new(Config::TILE, Config::TILE)
    fill_ellipse(c, 7.5, 2.8, 2.4, 2.4, look[:hair])                 # tête
    c.set(7, 4, look[:skin]); c.set(8, 4, look[:skin])               # visage
    (5..10).each { |x| (5..10).each { |y| c.set(x, y, look[:shirt]) } } # torse
    [[2, 4], [11, 13]].each do |x0, x1| # bras écartés
      (x0..x1).each { |x| c.set(x, 6, look[:shirt]); c.set(x, 7, look[:shirt]) }
    end
    c.set(2, 5, look[:skin]); c.set(13, 8, look[:skin])              # mains
    [[5, 6], [9, 10]].each { |x0, x1| (x0..x1).each { |x| (11..13).each { |y| c.set(x, y, look[:pants]) } } }
    [5, 6, 9, 10].each { |x| c.set(x, 14, look[:shoes]) }
    outline(c, [20, 16, 16, 255])
    c.to_image
  end

  # ------------------------------------------------- personnages debout

  PERSON_W = 12
  PERSON_H = 15

  # Planche d'un personnage vu de côté :
  # { [angle de vue, foulée] => image } avec
  #   angle de vue 0 = de face, 1 = trois-quarts avant, 2 = profil (tourné vers
  #   la droite de l'image), 3 = trois-quarts arrière, 4 = de dos
  #   (les vues 5, 6, 7 sont les vues 3, 2, 1 retournées en miroir)
  #   foulée -1, 0, 1 : jambes / bras dans le cycle de marche.
  def person_sheet(look)
    (0..4).to_a.product([-1, 0, 1]).to_h do |view, stride|
      [[view, stride], Gosu::Image.new(person(look, view, stride), retro: true)]
    end
  end

  # Un personnage debout, style chibi : grosse tête (8 x 7), petit corps.
  # 12 x 15 pixels (1 pixel = 1 pixel du monde), contour compris.
  def person(look, view, stride)
    c = Canvas.new(PERSON_W, PERSON_H)
    hair = look[:hair]
    skin = look[:skin]
    shirt = look[:shirt]
    pants = look[:pants]
    shoes = look[:shoes]
    eye = [30, 26, 24, 255]
    rect = ->(x0, y0, x1, y1, col) { (x0..x1).each { |x| (y0..y1).each { |y| c.set(x, y, col) } } }

    if view == 2 # ---------------------------------------- profil (vers la droite)
      # jambes courtes : l'une vers l'avant, l'autre vers l'arrière
      [-stride, stride].each_with_index do |s, i|
        col = i.zero? ? shade(pants, -18) : pants # jambe du fond plus sombre
        rect.(5 + s, 11, 6 + s, 12, col)
        rect.(5 + s, 13, 7 + s, 13, i.zero? ? shade(shoes, -10) : shoes)
      end
      rect.(4, 8, 7, 10, shirt)                    # torse
      # bras (côté visible), balancé à l'opposé de la jambe avant
      ax = 6 - stride
      rect.(ax, 8, ax, 9, shade(shirt, -14))
      c.set(ax, 10, skin)
      # tête : cheveux derrière et dessus, visage tourné à droite
      rect.(3, 1, 9, 7, skin)
      rect.(3, 1, 9, 2, hair)
      rect.(3, 3, 5, 6, hair)
      c.set(9, 3, hair)                            # mèche sur le front
      rect.(8, 4, 8, 5, eye)                       # grand œil
      c.set(3, 7, [0, 0, 0, 0])                    # nuque arrondie
    else
      front = view <= 1 # on voit le visage
      # jambes courtes : la jambe "avant" descend d'un pixel de plus
      [[4, stride], [6, -stride]].each do |x, s|
        bottom = 12 + s
        rect.(x, 11, x + 1, bottom, pants)
        rect.(x, bottom + 1, x + 1, bottom + 1, shoes)
      end
      rect.(3, 8, 8, 10, shirt)                    # torse
      rect.(3, 10, 8, 10, shade(pants, -10))       # ceinture
      # bras : balancement opposé aux jambes
      [[2, -stride], [9, stride]].each do |x, s|
        rect.(x, 8, x, 9 + [s, 0].min, shade(shirt, -10))
        c.set(x, 10 + [s, 0].min, skin)            # main
      end
      # grosse tête
      rect.(2, 1, 9, 7, hair)
      [[2, 1], [9, 1], [2, 7], [9, 7]].each { |x, y| c.set(x, y, [0, 0, 0, 0]) } # coins arrondis
      if front
        if view.zero?
          rect.(3, 3, 8, 7, skin)
          rect.(4, 3, 7, 3, hair)                  # frange
          rect.(4, 4, 4, 5, eye)                   # grands yeux
          rect.(7, 4, 7, 5, eye)
        else # trois-quarts avant : visage décalé vers la droite
          rect.(5, 3, 9, 7, skin)
          rect.(6, 3, 8, 3, hair)
          rect.(6, 4, 6, 5, eye)
          rect.(8, 4, 8, 5, eye)
          c.set(9, 7, [0, 0, 0, 0])
        end
      elsif view == 3
        rect.(9, 4, 9, 5, skin)                    # trois-quarts arrière : oreille
      end
    end
    outline(c, [20, 16, 16, 255])
    c
  end

  # Ombre douce sous les personnages.
  def shadow
    c = Canvas.new(Config::TILE, Config::TILE)
    fill_ellipse(c, 7.5, 7.5, 7.0, 7.0, [0, 0, 0, 70]) # ronde
    c.to_image
  end

  def fill_ellipse(c, cx, cy, rx, ry, color)
    c.rows.times do |y|
      c.columns.times do |x|
        nx = (x + 0.5 - (cx + 0.5)) / rx
        ny = (y + 0.5 - (cy + 0.5)) / ry
        c.set(x, y, color) if nx * nx + ny * ny <= 1.0
      end
    end
  end

  # Contour sombre autour des pixels opaques, pour bien lire la silhouette.
  def outline(c, color)
    opaque = ->(x, y) { x >= 0 && y >= 0 && x < c.columns && y < c.rows && c.get(x, y)[3] > 0 }
    edges = []
    c.rows.times do |y|
      c.columns.times do |x|
        next if opaque.(x, y)

        edges << [x, y] if [[1, 0], [-1, 0], [0, 1], [0, -1]].any? { |dx, dy| opaque.(x + dx, y + dy) }
      end
    end
    edges.each { |x, y| c.set(x, y, color) }
  end

  # ---------------------------------------------------------------- Ville

  T = Config::TILE

  # Remplit une tuile avec un bruit de couleurs (la première est majoritaire).
  def noise(c, rng, colors, main_ratio = 0.6)
    T.times do |y|
      T.times { |x| c.set(x, y, colors[rng.rand < main_ratio ? 0 : rng.rand(colors.size)]) }
    end
  end

  def shade(color, delta)
    r, g, b, a = color
    [(r + delta).clamp(0, 255), (g + delta).clamp(0, 255), (b + delta).clamp(0, 255), a]
  end

  def asphalt(seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    noise(c, rng, [[62, 62, 66, 255], [58, 58, 62, 255], [68, 68, 72, 255], [55, 55, 59, 255]])
    rng.rand(1..3).times { c.set(rng.rand(T), rng.rand(T), [84, 84, 88, 255]) }
    c.to_image
  end

  # Ligne médiane en pointillés, collée au bord indiqué de la tuile.
  def lane_dash(side)
    c = Canvas.new(T, T)
    col = [214, 190, 80, 255]
    (4..11).each do |i|
      case side
      when :left   then c.set(0, i, col)
      when :right  then c.set(T - 1, i, col)
      when :top    then c.set(i, 0, col)
      when :bottom then c.set(i, T - 1, col)
      end
    end
    c.to_image
  end

  # Passage piéton : bandes parallèles au sens de circulation.
  def crosswalk(vertical_traffic, seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    [2..5, 10..13].each do |band|
      band.each do |a|
        (1..14).each do |b|
          next if rng.rand < 0.06 # peinture un peu usée

          vertical_traffic ? c.set(a, b, [222, 222, 214, 255]) : c.set(b, a, [222, 222, 214, 255])
        end
      end
    end
    c.to_image
  end

  def sidewalk(seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    noise(c, rng, [[170, 167, 160, 255], [164, 161, 154, 255], [176, 173, 166, 255]], 0.7)
    T.times do |i|
      c.set(i, 0, [146, 143, 138, 255]) # joints des dalles
      c.set(0, i, [146, 143, 138, 255])
      c.set(i, 8, [152, 149, 144, 255])
      c.set(8, i, [152, 149, 144, 255])
    end
    c.to_image
  end

  # Bordure de trottoir du côté de la route.
  def curb(side)
    c = Canvas.new(T, T)
    dark  = [104, 102, 98, 255]
    light = [204, 202, 196, 255]
    T.times do |i|
      case side
      when :left   then c.set(0, i, dark);     c.set(1, i, light)
      when :right  then c.set(T - 1, i, dark); c.set(T - 2, i, light)
      when :top    then c.set(i, 0, dark);     c.set(i, 1, light)
      when :bottom then c.set(i, T - 1, dark); c.set(i, T - 2, light)
      end
    end
    c.to_image
  end

  ROOF_COLORS = {
    concrete: [146, 146, 142, 255],
    tar:      [84, 82, 80, 255],
    brick:    [150, 84, 64, 255],
    beige:    [194, 174, 138, 255],
    slate:    [92, 106, 128, 255],
    copper:   [92, 138, 118, 255]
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

  # ------------------------------------------------------------ Façades

  FLOOR = 24 # hauteur d'un étage, en pixels monde (personnage : 15, porte : 18)

  FACADE_COLORS = {
    concrete: [168, 166, 158, 255],
    tar:      [116, 106, 96, 255],
    brick:    [146, 70, 50, 255],
    beige:    [212, 192, 152, 255],
    slate:    [112, 122, 138, 255],
    copper:   [176, 166, 146, 255]
  }.freeze

  # Fenêtres de chaque style : plages horizontales [x0, x1] et verticale [y0, y1]
  # (y = 0 en haut de l'étage, FLOOR - 1 au sol).
  WINDOW_LAYOUTS = {
    concrete: [[[1, 14]], [7, 16]],          # bandeau vitré
    tar:      [[[3, 12]], [5, 11]],          # fenêtres hautes d'entrepôt
    brick:    [[[2, 6], [9, 13]], [5, 18]],  # deux fenêtres hautes et étroites
    beige:    [[[3, 12]], [6, 17]],          # une fenêtre avec rebord
    slate:    [[[0, 15]], [2, 21]],          # mur-rideau de bureaux
    copper:   [[[2, 6], [9, 13]], [7, 17]]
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
    Gosu::Image.new(c, retro: true, tileable: true) # tileable : pas de joint entre deux morceaux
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
    Gosu::Image.new(c, retro: true, tileable: true)
  end

  # Copie d'une image avec un trait d'1 pixel sur les bords demandés
  # (sides : :left, :right, :top, :bottom), de la couleur donnée : contour
  # d'un immeuble ou d'un groupe de stores, pas de chaque case.
  Edged = Struct.new(:width, :height, :to_blob)

  def edged(img, color, sides)
    @edged ||= {}
    @edged[[img.object_id, color, sides]] ||= begin
      w = img.width
      h = img.height
      blob = img.to_blob.dup
      px = [*color[0, 3], 255].pack("C4")
      set = ->(x, y) { blob[(y * w + x) * 4, 4] = px }
      h.times { |y| set.(0, y) } if sides.include?(:left)
      h.times { |y| set.(w - 1, y) } if sides.include?(:right)
      w.times { |x| set.(x, 0) } if sides.include?(:top)
      w.times { |x| set.(x, h - 1) } if sides.include?(:bottom)
      Edged.new(w, h, blob)
    end
  end

  # Bord avant du store (16 x 3) : simple bande rayée, un peu plus sombre.
  def awning_edge(color)
    c = Canvas.new(T, 3)
    3.times { |y| T.times { |x| c.set(x, y, shade((x / 2).even? ? color : AWNING_WHITE, -30)) } }
    Gosu::Image.new(c, retro: true, tileable: true)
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

  # ------------------------------------------------------ Volumes des toits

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
    Gosu::Image.new(c, retro: true)
  end

  # ------------------------------------------------------ Arbres, lampadaires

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

  # ------------------------------------------------------------------ ciel

  SKY_TOP     = [70, 118, 196].freeze  # bleu profond en haut
  SKY_HORIZON = [163, 194, 224].freeze # bleu pâle à l'horizon (= couleur du brouillard)
  SKY_W = 256
  SKY_H = 96
  SKY_HORIZON_ROW = 72 # ligne de l'horizon dans l'image (en dessous : couleur d'horizon)

  # Panorama du ciel (256 x 96), fait pour être enroulé sur un cylindre : la
  # gauche et la droite se raccordent. Dégradé + nuages pixel-art (bruit
  # fractal, ramené à 3 teintes), qui s'estompent vers l'horizon.
  def sky(seed)
    rng = Random.new(seed)
    c = Canvas.new(SKY_W, SKY_H)
    octaves = [[8, 4, 1.0], [16, 8, 0.5], [32, 16, 0.25], [64, 32, 0.125]].map do |gx, gy, amp|
      [gx, gy, amp, Array.new(gy + 1) { Array.new(gx) { rng.rand } }] # grille de valeurs (repliée en x)
    end
    norm = octaves.sum { |o| o[2] }
    smooth = ->(t) { t * t * (3 - 2 * t) }
    noise = lambda do |x, y|
      octaves.sum do |gx, gy, amp, grid|
        fx = x * gx / SKY_W.to_f
        fy = y * gy / SKY_HORIZON_ROW.to_f
        x0 = fx.floor
        y0 = [fy.floor, gy - 1].min
        tx = smooth.(fx - x0)
        ty = smooth.(fy - y0)
        a = grid[y0][x0 % gx]
        b = grid[y0][(x0 + 1) % gx]
        c2 = grid[y0 + 1][x0 % gx]
        d = grid[y0 + 1][(x0 + 1) % gx]
        amp * ((a * (1 - tx) + b * tx) * (1 - ty) + (c2 * (1 - tx) + d * tx) * ty)
      end / norm
    end

    SKY_H.times do |y|
      h = (y.to_f / SKY_HORIZON_ROW).clamp(0.0, 1.0) # 0 = haut, 1 = horizon
      base = SKY_TOP.zip(SKY_HORIZON).map { |t, z| (t + (z - t) * h**1.4).round }
      SKY_W.times do |x|
        col = base
        if y < SKY_HORIZON_ROW
          # plus de nuages vers le milieu du ciel, estompés près de l'horizon
          n = noise.(x, y) + 0.12 * Math.sin(Math::PI * h) - 0.1 * h**3
          col = if n > 0.66 then [244, 246, 250]
                elsif n > 0.6 then [214, 220, 232]
                elsif n > 0.56 then base.map { |v| (v * 0.9 + 18).round } # bord / ombre du nuage
                else base
                end
        end
        c.set(x, y, [*col, 255])
      end
    end
    c
  end

  # Bouffée de fumée ou de flamme (8 x 8) : disque irrégulier, plus clair
  # en haut à gauche, plus sombre en bas à droite.
  def puff(rgb, seed)
    rng = Random.new(seed * 31)
    c = Canvas.new(8, 8)
    8.times do |y|
      8.times do |x|
        dx = x - 3.5
        dy = y - 3.5
        next if dx * dx + dy * dy > 13.0 + rng.rand(-3.0..2.0)

        light = -(dx + dy) * 7
        c.set(x, y, shade([*rgb, 255], light.round))
      end
    end
    Gosu::Image.new(c, retro: true)
  end

  # Ombre ovale douce.
  def blob_shadow(w, h)
    c = Canvas.new(w, h)
    fill_ellipse(c, w / 2.0 - 0.5, h / 2.0 - 0.5, w / 2.0, h / 2.0, [0, 0, 0, 55])
    fill_ellipse(c, w / 2.0 - 0.5, h / 2.0 - 0.5, w / 2.0 - 2, h / 2.0 - 2, [0, 0, 0, 75])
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

  # ------------------------------------------------------------ panneaux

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

  # Contour sur le bord de l'image elle-même.
  def outline_rect(c, color)
    c.columns.times { |x| c.set(x, 0, color); c.set(x, c.rows - 1, color) }
    c.rows.times { |y| c.set(0, y, color); c.set(c.columns - 1, y, color) }
  end

  # ------------------------------------------------------------ Véhicules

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
