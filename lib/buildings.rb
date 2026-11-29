require_relative "textures"

# Prépare les bâtiments : façades étage par étage (rythme de fenêtres par
# immeuble, vitrines au rez-de-chaussée), murs mitoyens, toits et équipements
# de toit. Le dessin en 3D est fait par OpenGL (voir gl/world_mesh.rb).
class Buildings
  FLOOR = Textures::FLOOR

  # Éclairage selon l'orientation de la façade (lumière venant du haut-gauche).
  SIDE_LIGHT = { north: 1.0, west: 0.92, south: 0.78, east: 0.64 }.freeze

  # Une portion de mur d'une case de large : de a vers b (vus de l'extérieur,
  # de gauche à droite), avec une image par étage visible.
  # Rythme des fenêtres le long d'une façade (true = fenêtre, false = mur plein),
  # au choix selon le style. Les colonnes restent alignées d'un étage à l'autre.
  WINDOW_PATTERNS = {
    concrete: [[true, false], [true, true, false]],
    tar:      [[true, false, false], [true, false, false, false]],
    brick:    [[true, false], [true, false, false]],
    beige:    [[true, false], [true, true, false]],
    slate:    [[true]], # mur-rideau : vitré partout
    copper:   [[true, false], [true, false, false]]
  }.freeze

  # floors : [[n° d'étage, image, type], ...] ; awning : couleur du store (vitrine) ou nil
  Wall = Struct.new(:ax, :ay, :bx, :by, :floors, :awning)
  Entry = Struct.new(:building, :x0, :y0, :x1, :y1, :height, :roof, :walls, :props)

  # Équipement posé sur un toit : une boîte (emprise x0..x1, y0..y1, hauteur h
  # au-dessus du toit), avec une image pour le dessus et une couleur par côté.
  Prop = Struct.new(:x0, :y0, :x1, :y1, :h, :top, :colors)

  # Types d'équipements : taille au sol (px), hauteur, couleur.
  PROPS = {
    ac:      { size: [11, 8], h: 5,  color: [196, 198, 200, 255] },
    vent:    { size: [6, 6],  h: 4,  color: [150, 152, 156, 255] },
    chimney: { size: [6, 6],  h: 10, color: [150, 82, 62, 255] },
    tank:    { size: [12, 12], h: 13, color: [126, 92, 60, 255] },
    stairs:  { size: [24, 20], h: 11, color: nil } # couleur de la façade
  }.freeze

  attr_reader :entries # bâtiments prêts à dessiner (murs, toit, équipements)

  def initialize(city, seed: 1234)
    @city = city
    @rng = Random.new(seed + 77)
    @roof_cache = {}
    @prop_tops = {}
    @facades = {}
    @entries = city.buildings.map { |b| build_entry(b) }
  end

  private

  # ---------------------------------------------------------- préparation

  def build_entry(b)
    t = Config::TILE
    x0 = b.tx * t
    y0 = b.ty * t
    x1 = (b.tx + b.tw) * t
    y1 = (b.ty + b.th) * t
    pattern = WINDOW_PATTERNS.fetch(b.style).sample(random: @rng)
    plain = %i[blank blank pipe pilaster].sample(random: @rng) # décor des pans pleins
    awning = Textures::AWNING_COLORS.sample(random: @rng) # même store pour tout l'immeuble
    style = [b.style, pattern, plain, awning]
    walls = {
      # case voisine (pour les murs mitoyens) + extrémités a -> b vues de l'extérieur
      south: (0...b.tw).map { |i| wall(b, style, i, b.tx + i, b.ty + b.th, x0 + i * t, y1, x0 + (i + 1) * t, y1) },
      north: (0...b.tw).map { |i| wall(b, style, i, b.tx + i, b.ty - 1, x0 + (i + 1) * t, y0, x0 + i * t, y0) },
      west:  (0...b.th).map { |i| wall(b, style, i, b.tx - 1, b.ty + i, x0, y0 + i * t, x0, y0 + (i + 1) * t) },
      east:  (0...b.th).map { |i| wall(b, style, i, b.tx + b.tw, b.ty + i, x1, y0 + (i + 1) * t, x1, y0 + i * t) }
    }
    walls.each_value(&:compact!)
    Entry.new(b, x0, y0, x1, y1, b.floors * FLOOR, roof_tiles(b), walls, roof_props(b))
  end

  # Un segment de mur (colonne n° col de la façade) ; si la case voisine est
  # un autre bâtiment, le mur ne commence qu'au-dessus de son toit.
  def wall(b, style, col, ntx, nty, ax, ay, bx, by)
    neighbour = @city.building_at(ntx, nty)
    start = neighbour ? neighbour.floors : 0
    return nil if start >= b.floors

    name, pattern, plain, awning = style
    has_window = pattern[col % pattern.size]
    shop = false
    floors = (start...b.floors).map do |f|
      kind = has_window ? :window : plain
      kind = ground_floor_kind || kind if f.zero?
      shop = true if kind == :shop
      [f, facade(name, kind), kind]
    end
    Wall.new(ax, ay, bx, by, floors, shop ? awning : nil)
  end

  # Rez-de-chaussée : parfois une vitrine ou une porte, sinon le motif normal.
  def ground_floor_kind
    r = @rng.rand
    return :shop if r < 0.3
    return :door if r < 0.42

    nil
  end

  def facade(style, kind)
    variants = @facades[[style, kind]] ||= Array.new(4) do |i|
      Textures.facade(style, 9000 + City::ROOF_STYLES.index(style) * 50 + i * 7 + kind.length, kind)
    end
    variants.sample(random: @rng)
  end

  def roof_tiles(b)
    t = Config::TILE
    tiles = []
    b.th.times do |dy|
      b.tw.times do |dx|
        edges = []
        edges << :top    if dy.zero?
        edges << :bottom if dy == b.th - 1
        edges << :left   if dx.zero?
        edges << :right  if dx == b.tw - 1
        layers = [roof_tile(b.style, edges)]
        tiles << [(b.tx + dx) * t, (b.ty + dy) * t, layers]
      end
    end
    tiles
  end

  # Répartit des équipements sur les cases intérieures du toit (pas sur le bord).
  def roof_props(b)
    t = Config::TILE
    free = []
    (1...b.th - 1).each { |dy| (1...b.tw - 1).each { |dx| free << [dx, dy] } }
    return [] if free.empty?

    props = []
    # Grande cage d'escalier (2x2 cases) sur les toits assez grands.
    if b.tw >= 5 && b.th >= 5 && @rng.rand < 0.75
      dx = @rng.rand(1..b.tw - 3)
      dy = @rng.rand(1..b.th - 3)
      zone = [[dx, dy], [dx + 1, dy], [dx, dy + 1], [dx + 1, dy + 1]]
      if (zone & free).size == 4
        free -= zone
        props << make_prop(b, :stairs, (b.tx + dx) * t, (b.ty + dy) * t, t * 2)
      end
    end

    count = @rng.rand(1..(free.size / 6).clamp(1, 8))
    kinds = %i[ac ac ac vent vent tank]
    kinds += %i[chimney chimney] if %i[brick beige].include?(b.style)
    free.shuffle(random: @rng).first(count).each do |dx, dy|
      props << make_prop(b, kinds.sample(random: @rng), (b.tx + dx) * t, (b.ty + dy) * t, t)
    end
    props
  end

  # Un équipement placé au hasard dans une zone carrée (tx, ty, taille).
  def make_prop(b, kind, zx, zy, zone)
    spec = PROPS.fetch(kind)
    w, h = spec[:size]
    w, h = h, w if kind != :stairs && @rng.rand < 0.5 # tourné d'un quart de tour
    x0 = zx + @rng.rand(0..[zone - w, 0].max)
    y0 = zy + @rng.rand(0..[zone - h, 0].max)
    base = spec[:color] || Textures::FACADE_COLORS.fetch(b.style)
    top = @prop_tops[[kind, w, h, base]] ||= Textures.prop_top(kind, w, h, base)
    colors = SIDE_LIGHT.to_h do |side, light|
      [side, [color_of(base, light), color_of(base, light * 0.75)]]
    end
    Prop.new(x0, y0, x0 + w, y0 + h, spec[:h], top, colors)
  end

  def color_of(rgb, f)
    Gosu::Color.rgba(*rgb[0, 3].map { |v| (v * f).round.clamp(0, 255) }, 255)
  end

  # Tuiles de toit générées une fois par (style, bords), en 3 variantes.
  def roof_tile(style, edges)
    variants = @roof_cache[[style, edges]] ||= Array.new(3) do |i|
      mask = %i[top bottom left right].each_with_index.sum { |s, bit| edges.include?(s) ? 1 << bit : 0 }
      Textures.roof(style, 5000 + City::ROOF_STYLES.index(style) * 100 + mask * 4 + i, edges)
    end
    variants.sample(random: @rng)
  end
end
