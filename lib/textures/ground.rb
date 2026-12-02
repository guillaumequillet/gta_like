# Sol de la ville : herbe, asphalte et marquages, trottoirs.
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

  T = Config::TILE

  # Remplit une tuile avec un bruit de couleurs (la première est majoritaire).
  def noise(c, rng, colors, main_ratio = 0.6)
    T.times do |y|
      T.times { |x| c.set(x, y, colors[rng.rand < main_ratio ? 0 : rng.rand(colors.size)]) }
    end
  end

  def asphalt(seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    noise(c, rng, [[62, 62, 66, 255], [58, 58, 62, 255], [68, 68, 72, 255], [55, 55, 59, 255]])
    rng.rand(1..3).times { c.set(rng.rand(T), rng.rand(T), [84, 84, 88, 255]) }
    c.to_image
  end

  # Ligne médiane en pointillés, collée au bord indiqué de la tuile.
  def lane_dash(side, white: false)
    c = Canvas.new(T, T)
    col = white ? [222, 222, 214, 255] : [214, 190, 80, 255]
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

  # Bordure de trottoir du côté de la route : arête claire (la marche
  # elle-même est en volume, voir curb_face).
  def curb(side)
    c = Canvas.new(T, T)
    dark  = [214, 212, 206, 255]
    light = [194, 192, 186, 255]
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

  # Face verticale d'une bordure de trottoir (2 px de haut à l'écran : on
  # n'y voit que la teinte). lit : tournée vers la lumière (haut-gauche).
  def curb_face(lit)
    c = Canvas.new(T, T)
    base = lit ? [186, 184, 178, 255] : [128, 126, 122, 255]
    T.times { |y| T.times { |x| c.set(x, y, y > 11 ? shade(base, -18) : base) } }
    c.to_image
  end

  WATER = [[38, 84, 104, 255], [42, 92, 112, 255], [34, 78, 98, 255], [46, 98, 118, 255]].freeze

  # Eau du fleuve : bleu-vert sombre, petites vagues claires (la texture
  # défile dans le shader du sol).
  def water(seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    noise(c, rng, WATER, 0.5)
    rng.rand(2..3).times do
      x = rng.rand(T)
      y = rng.rand(T)
      len = rng.rand(2..4)
      len.times { |i| c.set((x + i) % T, y, [96, 146, 162, 255]) }
      c.set((x + 1) % T, (y + 1) % T, [70, 120, 140, 255])
    end
    c.to_image
  end

  # Mur de quai en pierres de taille (rangs de 4 px, joints décalés),
  # couronnement clair en haut, traces d'humidité en bas.
  def quay_wall(seed, lit)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    base = lit ? [168, 156, 132, 255] : [124, 114, 96, 255]
    T.times do |y|
      row = y / 4
      T.times do |x|
        joint = y % 4 == 3 || (x + (row.odd? ? 4 : 0)) % 8 == 7
        col = joint ? shade(base, -34) : shade(base, [0, 0, -6, 6].sample(random: rng))
        col = shade(col, 22) if y < 2 # couronnement
        col = shade(col, -26) if y > 12 # humide, près de l'eau
        c.set(x, y, col)
      end
    end
    c.to_image
  end

  # Flanc d'un pont de pierre : une arche (partie "part" sur "parts" cases
  # de large), l'ouverture sombre au-dessus de l'eau, claveaux autour.
  def bridge_arch(part, parts, lit)
    c = Canvas.new(T, T)
    base = lit ? [178, 166, 140, 255] : [132, 122, 102, 255]
    w = parts * T
    cx = w / 2.0
    rx = w / 2.0 - 5
    ry = 11.0
    T.times do |y|
      T.times do |x|
        gx = part * T + x # position dans toute l'arche
        d = ((gx + 0.5 - cx) / rx)**2 + ((y + 0.5 - T) / ry)**2 # ellipse posée sur l'eau
        col = if d < 1.0 then [26, 34, 38, 255]                       # sous l'arche
              elsif d < 1.35 then shade(base, (gx / 3).even? ? 10 : -12) # claveaux
              else
                joint = y % 4 == 3 || (gx + ((y / 4).odd? ? 4 : 0)) % 8 == 7
                joint ? shade(base, -30) : base
              end
        col = shade(base, 26) if y < 2 # corniche
        c.set(x, y, col)
      end
    end
    c.to_image
  end

  # Sol de parking / de station : béton clair en grandes dalles.
  def lot(seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    noise(c, rng, [[118, 118, 120, 255], [112, 112, 114, 255], [124, 124, 126, 255]], 0.7)
    T.times { |i| c.set(i, 0, [100, 100, 102, 255]); c.set(0, i, [100, 100, 102, 255]) }
    rng.rand(0..2).times { c.set(rng.rand(T), rng.rand(T), [96, 94, 92, 255]) } # taches d'huile
    c.to_image
  end

  # Ligne blanche d'une place de parking, sur le bord gauche / droit.
  def stall_line(side)
    c = Canvas.new(T, T)
    T.times { |y| c.set(side == :left ? 0 : T - 1, y, [226, 226, 218, 255]) }
    c.to_image
  end

  # Parvis : dalles de pierre claire, plus grandes que celles du trottoir.
  def plaza(seed)
    rng = Random.new(seed)
    c = Canvas.new(T, T)
    noise(c, rng, [[196, 188, 170, 255], [190, 182, 164, 255], [202, 194, 176, 255]], 0.7)
    T.times { |i| c.set(i, 0, [168, 160, 144, 255]); c.set(0, i, [168, 160, 144, 255]) }
    c.to_image
  end
end
