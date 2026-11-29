require_relative "textures"
require_relative "city"

# Sol de la ville en tuiles + collisions.
# Chaque case a une pile d'images (base + calques : bordures, marquages),
# dessinée par OpenGL (voir gl/gl_world.rb).
class Tilemap
  SHADOW_PER_FLOOR = 3 # longueur de l'ombre portée par étage (pixels monde)

  attr_reader :width, :height, :city

  # scenery : obstacles du mobilier urbain (troncs, poteaux), optionnel.
  def initialize(city, scenery: nil, seed: 1234)
    @city   = city
    @scenery = scenery
    @width  = city.width
    @height = city.height
    @rng = Random.new(seed)
    build_textures(seed)
    @ground = Array.new(@height) { |ty| Array.new(@width) { |tx| ground_layers(tx, ty) } }
  end

  def pixel_width  = @width * Config::TILE
  def pixel_height = @height * Config::TILE

  # Peut-on marcher sur ce point (coordonnées monde) ?
  def solid_at?(x, y)
    kind = @city.kind((x / Config::TILE).floor, (y / Config::TILE).floor)
    return true if kind == :building || kind == :outside

    @scenery ? @scenery.solid_at?(x, y) : false
  end

  # Ce point est-il dans un bâtiment ? (caméra poursuite)
  def building_at?(x, y)
    @city.kind((x / Config::TILE).floor, (y / Config::TILE).floor) == :building
  end

  # Petits obstacles ronds proches : [[x, y, rayon], ...]
  def obstacles_near(x, y, radius)
    @scenery ? @scenery.obstacles_near(x, y, radius) : []
  end

  # Chaque calque d'image du sol : (tx, ty, image Gosu). Sert au rendu OpenGL.
  def each_ground_layer
    @ground.each_with_index do |row, ty|
      row.each_with_index { |layers, tx| layers.each { |img| yield tx, ty, img } }
    end
  end

  private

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
