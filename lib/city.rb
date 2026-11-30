require_relative "config"

# Plan de la ville : une grille de pâtés de maisons séparés par des routes.
#
# Sur un axe, la ville se répète tous les PERIOD tuiles :
#   [ route ROAD ][ trottoir | intérieur du pâté | trottoir ] [ route ] ...
# et se termine par une dernière route.
#
# Pâtés : (bi, bj) de 0 à blocks_x - 1 / blocks_y - 1.
# Carrefours : (kx, ky) de 0 à blocks_x / blocks_y ; le carrefour (kx, ky)
# est au coin nord-ouest du pâté (kx, ky).
class City
  ROAD     = 6  # largeur d'une route (2 voies de 3 cases)
  SIDEWALK = 2  # largeur du trottoir autour d'un pâté
  BLOCK    = 16 # pâté complet, trottoirs compris
  PERIOD   = ROAD + BLOCK
  INNER    = BLOCK - SIDEWALK * 2 # zone constructible d'un pâté

  ROOF_STYLES = %i[concrete tar brick beige slate copper].freeze

  # floors : nombre d'étages (la hauteur vient de là).
  Building = Struct.new(:tx, :ty, :tw, :th, :style, :floors)

  attr_reader :width, :height, :blocks_x, :blocks_y, :buildings

  def initialize(blocks_x, blocks_y, seed: 1234)
    @blocks_x = blocks_x
    @blocks_y = blocks_y
    @width  = blocks_x * PERIOD + ROAD
    @height = blocks_y * PERIOD + ROAD
    @rng = Random.new(seed)
    @kind = Array.new(@height) { Array.new(@width, :road) }
    @owner = Array.new(@height) { Array.new(@width) } # bâtiment occupant chaque case
    @buildings = []
    each_block { |tx, ty| build_block(tx, ty) }
  end

  # :road, :sidewalk, :park, :building (ou :outside hors de la carte)
  def kind(tx, ty)
    return :outside unless inside?(tx, ty)

    @kind[ty][tx]
  end

  def road?(tx, ty) = kind(tx, ty) == :road

  # Même chose en coordonnées monde (pixels).
  def kind_at(x, y) = kind((x / Config::TILE).floor, (y / Config::TILE).floor)

  # Le bâtiment qui occupe cette case, ou nil.
  def building_at(tx, ty)
    inside?(tx, ty) ? @owner[ty][tx] : nil
  end

  # La route est-elle verticale / horizontale à cet endroit ?
  # (les deux à la fois = carrefour)
  def vertical_road?(tx, _ty)   = (tx % PERIOD) < ROAD
  def horizontal_road?(_tx, ty) = (ty % PERIOD) < ROAD

  # Coin nord-ouest du pâté (bi, bj), trottoir compris, en cases.
  def block_origin(bi, bj) = [bi * PERIOD + ROAD, bj * PERIOD + ROAD]

  # Chaque pâté : coin nord-ouest (en cases).
  def each_block
    @blocks_y.times { |bj| @blocks_x.times { |bi| yield(*block_origin(bi, bj)) } }
  end

  # Centre du carrefour (kx, ky), en pixels monde.
  def intersection_center(kx, ky)
    t = Config::TILE
    [(kx * PERIOD + ROAD / 2.0) * t, (ky * PERIOD + ROAD / 2.0) * t]
  end

  def intersection?(kx, ky) = kx.between?(0, @blocks_x) && ky.between?(0, @blocks_y)

  private

  def inside?(tx, ty) = tx >= 0 && ty >= 0 && tx < @width && ty < @height

  def build_block(x0, y0)
    fill(x0, y0, BLOCK, BLOCK, :sidewalk)
    ix = x0 + SIDEWALK
    iy = y0 + SIDEWALK
    r = @rng.rand
    if r < 0.12
      fill(ix, iy, INNER, INNER, :park)
    elsif r < 0.35
      add_building(ix, iy, INNER, INNER)
    elsif r < 0.65
      cut = @rng.rand(5..7)
      if @rng.rand < 0.5
        add_building(ix, iy, cut, INNER)
        add_building(ix + cut, iy, INNER - cut, INNER)
      else
        add_building(ix, iy, INNER, cut)
        add_building(ix, iy + cut, INNER, INNER - cut)
      end
    else
      cx = @rng.rand(5..7)
      cy = @rng.rand(5..7)
      add_building(ix, iy, cx, cy)
      add_building(ix + cx, iy, INNER - cx, cy)
      add_building(ix, iy + cy, cx, INNER - cy)
      add_building(ix + cx, iy + cy, INNER - cx, INNER - cy)
    end
  end

  def add_building(tx, ty, tw, th)
    # Les grands bâtiments ont plus de chances d'être hauts.
    floors = @rng.rand(2..4) + (tw * th > 50 ? @rng.rand(0..3) : 0)
    b = Building.new(tx, ty, tw, th, ROOF_STYLES.sample(random: @rng), floors)
    @buildings << b
    fill(tx, ty, tw, th, :building)
    th.times { |dy| tw.times { |dx| @owner[ty + dy][tx + dx] = b } }
  end

  def fill(tx, ty, tw, th, kind)
    th.times do |dy|
      tw.times { |dx| @kind[ty + dy][tx + dx] = kind }
    end
  end
end
