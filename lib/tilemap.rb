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

  # Hauteur du sol en un point monde (trottoir surélevé, eau en contrebas).
  def ground_z(x, y) = @city.ground_z(x, y)

  # Peut-on marcher sur ce point (coordonnées monde) ?
  def solid_at?(x, y)
    kind = @city.kind_at(x, y)
    return true if kind == :building || kind == :outside || kind == :water

    @scenery.solid_at?(x, y)
  end

  # Ce point est-il dans un bâtiment ? (caméra poursuite)
  def building_at?(x, y) = @city.kind_at(x, y) == :building

  # Petits obstacles ronds proches : [[x, y, rayon], ...]
  def obstacles_near(x, y, radius) = @scenery.obstacles_near(x, y, radius)

  # Chaque case du sol : (tx, ty, hauteur, tuile). Sert au rendu OpenGL.
  def each_tile
    @ground.each_with_index do |row, ty|
      row.each_with_index { |tile, tx| yield tx, ty, @city.height_at(tx, ty), tile }
    end
  end

  # Faces verticales du sol, là où deux cases voisines n'ont pas la même
  # hauteur : bordures des trottoirs, murs des quais, flancs des ponts.
  # Chaque face : (a, b, z_bas, z_haut, tuile) ; a -> b le long du bord
  # (sens de la texture).
  def each_face
    t = Config::TILE
    @height.times do |ty|
      @width.times do |tx|
        h = @city.height_at(tx, ty)
        # [voisin, bord commun (de a vers b, vu du voisin), côté tourné vers le voisin]
        [[[tx, ty - 1], [tx * t, ty * t], [(tx + 1) * t, ty * t], :north],
         [[tx, ty + 1], [(tx + 1) * t, (ty + 1) * t], [tx * t, (ty + 1) * t], :south],
         [[tx - 1, ty], [tx * t, (ty + 1) * t], [tx * t, ty * t], :west],
         [[tx + 1, ty], [(tx + 1) * t, ty * t], [(tx + 1) * t, (ty + 1) * t], :east]].each do |(nx, ny), a, b, side|
          next if @city.kind(nx, ny) == :outside

          low = @city.height_at(nx, ny)
          next unless low < h

          yield a, b, low, h, face_tile(tx, ty, nx, ny, side)
        end
      end
    end
  end

  # Tuiles de la diagonale (dessinée à part, droite, par-dessus les cases) :
  # chaussée, trottoir, face de la bordure.
  def diagonal_tiles
    @diagonal_tiles ||= { road: merged([@tex[:asphalt][0]]), walk: merged([@tex[:sidewalk][0]]),
                          curb: merged([@tex[:curb_face][true]]),
                          paint: merged([Canvas.new(Config::TILE, Config::TILE, [214, 190, 80, 255]).to_image]) }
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
      white_dash: %i[left right top bottom].to_h { |s| [s, Textures.lane_dash(s, white: true)] },
      curb:      %i[left right top bottom].to_h { |s| [s, Textures.curb(s)] },
      water:     Array.new(4) { |i| Textures.water(seed + 500 + i) },
      lot:       Array.new(3) { |i| Textures.lot(seed + 600 + i) },
      plaza:     Array.new(3) { |i| Textures.plaza(seed + 700 + i) },
      stall:     %i[left right].to_h { |s| [s, Textures.stall_line(s)] },
      # faces verticales : éclairées (tournées vers le nord / l'ouest) ou à l'ombre
      curb_face: [true, false].to_h { |lit| [lit, Textures.curb_face(lit)] },
      quay:      [true, false].to_h { |lit| [lit, Array.new(3) { |i| Textures.quay_wall(seed + 800 + i, lit) }] },
      arch:      [true, false].to_h { |lit| [lit, Array.new(ARCH) { |i| Textures.bridge_arch(i, ARCH, lit) }] }
    }
  end

  ARCH = 4 # largeur d'une arche des ponts (cases)

  # Image d'une face verticale (fusionnée comme les tuiles du sol).
  def face_tile(tx, ty, nx, ny, side)
    lit = %i[north west].include?(side) # la lumière vient du haut-gauche
    img = if !@city.water?(nx, ny) then @tex[:curb_face][lit]
          elsif @city.on_bridge?(tx, ty) # flanc du pont : arches
            part = (ty - @city.river_y0 - City::QUAY) % ARCH
            part = ARCH - 1 - part if side == :west # (vu de l'eau, de gauche à droite)
            @tex[:arch][lit][part]
          else @tex[:quay][lit][(tx * 7 + ty * 3) % 3]
          end
    merged([img])
  end

  def pick(key) = @tex[key].sample(random: @rng)

  def ground_layers(tx, ty)
    case @city.kind(tx, ty)
    when :road     then road_layers(tx, ty)
    when :park     then [@rng.rand < 0.08 ? pick(:flowers) : pick(:grass)]
    when :median   then curbs([pick(:grass)], tx, ty)
    when :water    then [pick(:water)]
    when :plaza    then [pick(:plaza)]
    when :lot
      layers = [pick(:lot)]
      layers << @tex[:stall][:left] if @city.stall_line?(tx, ty)
      layers << @tex[:stall][:right] if @city.stall_line?(tx + 1, ty)
      layers
    else sidewalk_layers(tx, ty) # trottoir (et sol sous les bâtiments)
    end
  end

  # Marquages : passages piétons au bout des tronçons (contre les
  # carrefours), ligne jaune au milieu, et sur l'avenue des pointillés blancs
  # entre les deux voies de chaque sens. (Carrefours et diagonale : asphalte nu.)
  def road_layers(tx, ty)
    layers = [pick(:asphalt)]
    kx = @city.col_at(tx)
    ky = @city.row_at(ty)
    return layers if kx.nil? == ky.nil?

    if kx # route verticale
      if @city.row_at(ty - 1) || @city.row_at(ty + 1)
        layers << @tex[:cross_v]
      else
        lane_marks(layers, tx - @city.col_x(kx), @city.col_w(kx), %i[right left])
      end
    elsif @city.col_at(tx - 1) || @city.col_at(tx + 1)
      layers << @tex[:cross_h]
    else
      lane_marks(layers, ty - @city.row_y(ky), @city.row_h(ky), %i[bottom top])
    end
    layers
  end

  # Ligne du milieu (sauf s'il y a un terre-plein) et séparation des voies
  # de l'avenue. sides : [bord vers les numéros croissants, bord opposé].
  def lane_marks(layers, i, w, sides)
    after, before = sides
    if w == City::ROAD
      layers << @tex[:dash][after] if i == w / 2 - 1
      layers << @tex[:dash][before] if i == w / 2
    else # avenue : 3 + 3 cases, terre-plein, 3 + 3 cases
      lane = (w - City::MEDIAN) / 4
      [lane, w - lane].each do |edge|
        layers << @tex[:white_dash][after] if i == edge - 1
        layers << @tex[:white_dash][before] if i == edge
      end
    end
  end

  def sidewalk_layers(tx, ty) = curbs([pick(:sidewalk)], tx, ty)

  # Arête claire de la bordure, du côté de la route.
  def curbs(layers, tx, ty)
    layers << @tex[:curb][:left]   if @city.road?(tx - 1, ty)
    layers << @tex[:curb][:right]  if @city.road?(tx + 1, ty)
    layers << @tex[:curb][:top]    if @city.road?(tx, ty - 1)
    layers << @tex[:curb][:bottom] if @city.road?(tx, ty + 1)
    layers
  end
end
