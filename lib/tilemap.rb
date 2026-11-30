require_relative "textures"
require_relative "city"

# Sol de la ville en tuiles + collisions.
# Chaque case a une pile d'images (base + calques : bordures, marquages),
# fusionnée en une seule tuile opaque, dessinée par OpenGL (voir
# gl/gl_world.rb). Fusionnée, car un calque transparent fin (ligne de 1 px)
# disparaîtrait par endroits dans les versions réduites de la texture : il
# clignoterait au loin.
class Tilemap
  # Tuile fusionnée : se lit comme une image (largeur, hauteur, pixels RGBA).
  Tile = Struct.new(:width, :height, :to_blob)

  attr_reader :width, :height, :city

  # scenery : obstacles du mobilier urbain (troncs, poteaux).
  def initialize(city, scenery, seed: 1234)
    @city   = city
    @scenery = scenery
    @width  = city.width
    @height = city.height
    @rng = Random.new(seed)
    build_textures(seed)
    @tiles = {} # pile d'images (par identité) -> tuile fusionnée
    @ground = Array.new(@height) { |ty| Array.new(@width) { |tx| merged(ground_layers(tx, ty)) } }
  end

  # Peut-on marcher sur ce point (coordonnées monde) ?
  def solid_at?(x, y)
    kind = @city.kind_at(x, y)
    return true if kind == :building || kind == :outside

    @scenery.solid_at?(x, y)
  end

  # Ce point est-il dans un bâtiment ? (caméra poursuite)
  def building_at?(x, y) = @city.kind_at(x, y) == :building

  # Petits obstacles ronds proches : [[x, y, rayon], ...]
  def obstacles_near(x, y, radius) = @scenery.obstacles_near(x, y, radius)

  # Chaque case du sol : (tx, ty, tuile). Sert au rendu OpenGL.
  def each_tile
    @ground.each_with_index do |row, ty|
      row.each_with_index { |tile, tx| yield tx, ty, tile }
    end
  end

  private

  # Les calques empilés en une seule image opaque (mêmes calques -> même tuile).
  def merged(layers)
    @tiles[layers.map(&:object_id)] ||= begin
      px = layers.first.to_blob.dup
      layers.drop(1).each do |img|
        over = img.to_blob
        (0...px.bytesize / 4).each do |i|
          a = over.getbyte(i * 4 + 3)
          next if a.zero?

          3.times do |k|
            j = i * 4 + k
            px.setbyte(j, (over.getbyte(j) * a + px.getbyte(j) * (255 - a)) / 255)
          end
        end
      end
      Tile.new(Config::TILE, Config::TILE, px)
    end
  end

  def build_textures(seed)
    @tex = {
      grass:     Array.new(4) { |i| Textures.grass(seed + i) },
      flowers:   Array.new(2) { |i| Textures.flowers(seed + 100 + i) },
      asphalt:   Array.new(4) { |i| Textures.asphalt(seed + 200 + i) },
      sidewalk:  Array.new(3) { |i| Textures.sidewalk(seed + 300 + i) },
      cross_v:   Textures.crosswalk(true, seed + 400),
      cross_h:   Textures.crosswalk(false, seed + 401),
      dash:      %i[left right top bottom].to_h { |s| [s, Textures.lane_dash(s)] },
      curb:      %i[left right top bottom].to_h { |s| [s, Textures.curb(s)] }
    }
  end

  def pick(key) = @tex[key].sample(random: @rng)

  def ground_layers(tx, ty)
    case @city.kind(tx, ty)
    when :road     then road_layers(tx, ty)
    when :park     then [@rng.rand < 0.08 ? pick(:flowers) : pick(:grass)]
    else sidewalk_layers(tx, ty) # trottoir (et sol sous les bâtiments)
    end
  end

  def road_layers(tx, ty)
    layers = [pick(:asphalt)]
    vertical   = @city.vertical_road?(tx, ty)
    horizontal = @city.horizontal_road?(tx, ty)
    return layers if vertical && horizontal # carrefour : asphalte nu

    p = City::PERIOD
    if vertical
      local = ty % p # position le long de la route
      if local == City::ROAD || local == p - 1
        layers << @tex[:cross_v]
      else
        lane = tx % p
        layers << @tex[:dash][:right] if lane == City::ROAD / 2 - 1 # ligne au milieu
        layers << @tex[:dash][:left]  if lane == City::ROAD / 2
      end
    else
      local = tx % p
      if local == City::ROAD || local == p - 1
        layers << @tex[:cross_h]
      else
        lane = ty % p
        layers << @tex[:dash][:bottom] if lane == City::ROAD / 2 - 1
        layers << @tex[:dash][:top]    if lane == City::ROAD / 2
      end
    end
    layers
  end

  def sidewalk_layers(tx, ty)
    layers = [pick(:sidewalk)]
    layers << @tex[:curb][:left]   if @city.road?(tx - 1, ty)
    layers << @tex[:curb][:right]  if @city.road?(tx + 1, ty)
    layers << @tex[:curb][:top]    if @city.road?(tx, ty - 1)
    layers << @tex[:curb][:bottom] if @city.road?(tx, ty + 1)
    layers
  end
end
