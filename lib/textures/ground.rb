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
end
