# Plan de la ville : une grille de blocs séparés par des routes.
#
# Sur un axe, la ville se répète tous les PERIOD tuiles :
#   [ route ROAD ][ trottoir | intérieur du bloc | trottoir ] [ route ] ...
# et se termine par une dernière route.
class City
  ROAD     = 6  # largeur d'une route (2 voies de 3 cases)
  SIDEWALK = 2  # largeur du trottoir autour d'un bloc
  BLOCK    = 16 # bloc complet, trottoirs compris
  PERIOD   = ROAD + BLOCK
  INNER    = BLOCK - SIDEWALK * 2 # zone constructible d'un bloc

  ROOF_STYLES = %i[concrete tar brick beige slate copper].freeze

  # floors : nombre d'étages (la hauteur vient de là).
  Building = Struct.new(:tx, :ty, :tw, :th, :style, :floors)

  attr_reader :width, :height, :buildings

  def initialize(blocks_x, blocks_y, seed: 1234)
    @width  = blocks_x * PERIOD + ROAD
    @height = blocks_y * PERIOD + ROAD
    @rng = Random.new(seed)
    @kind = Array.new(@height) { Array.new(@width, :road) }
    @owner = Array.new(@height) { Array.new(@width) } # bâtiment occupant chaque case
    @buildings = []

    blocks_y.times do |by|
      blocks_x.times { |bx| build_block(bx * PERIOD + ROAD, by * PERIOD + ROAD) }
    end
  end

  # :road, :sidewalk, :park ou :building
  def kind(tx, ty)
    return :outside if tx.negative? || ty.negative? || tx >= @width || ty >= @height

    @kind[ty][tx]
  end

  def road?(tx, ty) = kind(tx, ty) == :road

  # Le bâtiment qui occupe cette case, ou nil.
  def building_at(tx, ty)
    return nil if tx.negative? || ty.negative? || tx >= @width || ty >= @height

    @owner[ty][tx]
  end

  # La route est-elle verticale / horizontale à cet endroit ?
  # (les deux à la fois = carrefour)
  def vertical_road?(tx, _ty)   = (tx % PERIOD) < ROAD
  def horizontal_road?(_tx, ty) = (ty % PERIOD) < ROAD

  private

  def build_block(x0, y0)
    BLOCK.times do |dy|
      BLOCK.times { |dx| @kind[y0 + dy][x0 + dx] = :sidewalk }
    end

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
