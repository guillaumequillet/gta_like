require_relative "config"

# Plan de la ville : une grille de pâtés de maisons séparés par des routes,
# coupée par une rivière (une rangée de pâtés remplacée par l'eau), que l'on
# traverse par quelques ponts. Inspiré des villes au bord d'un fleuve : quais
# avec promenade et parapet, centre plus haut au nord, quartiers plus bas au sud.
#
# Sur un axe, la ville se répète tous les PERIOD tuiles :
#   [ route ROAD ][ trottoir | intérieur du pâté | trottoir ] [ route ] ...
# et se termine par une dernière route.
#
# Pâtés : (bi, bj) de 0 à blocks_x - 1 / blocks_y - 1 (sauf la rangée de la
# rivière). Carrefours : (kx, ky) de 0 à blocks_x / blocks_y ; le carrefour
# (kx, ky) est au coin nord-ouest du pâté (kx, ky). Deux carrefours voisins
# sont reliés par un tronçon de route (link?), sauf au-dessus de l'eau.
#
# Hauteur du sol : la route est à 0, les trottoirs (et l'intérieur des
# pâtés) un peu plus haut, l'eau en contrebas des quais.
class City
  ROAD     = 6  # largeur d'une route (2 voies de 3 cases)
  SIDEWALK = 2  # largeur du trottoir autour d'un pâté
  BLOCK    = 16 # pâté complet, trottoirs compris
  PERIOD   = ROAD + BLOCK
  INNER    = BLOCK - SIDEWALK * 2 # zone constructible d'un pâté

  CURB_H      = 2.0  # hauteur des trottoirs (px monde)
  WATER_DEPTH = 16.0 # l'eau est 16 px sous la route
  QUAY        = 2    # largeur de la promenade des quais (cases)

  RIVER_ROW = 4      # rangée de pâtés occupée par la rivière
  BRIDGES   = [2, 5].freeze # routes verticales (kx) qui la traversent

  # Pâtés à part : supermarché, hôpital, station-service.
  SPECIAL_BLOCKS = { [4, 3] => :market, [5, 5] => :hospital, [1, 5] => :station }.freeze

  ROOF_STYLES = %i[concrete tar brick beige slate copper].freeze

  # Petits commerces (enseigne au-dessus des vitrines).
  SHOPS = %i[boulangerie pharmacie cafe tabac presse fleuriste].freeze

  DIRS = [[0, -1], [1, 0], [0, 1], [-1, 0]].freeze # nord, est, sud, ouest

  # floors : nombre d'étages (la hauteur vient de là) ; shop : commerce
  # (enseigne) ou nil.
  Building = Struct.new(:tx, :ty, :tw, :th, :style, :floors, :shop)

  # Station-service : la cour (cases), sous l'auvent et avec les pompes.
  Station = Struct.new(:tx, :ty, :tw, :th)

  attr_reader :width, :height, :blocks_x, :blocks_y, :buildings, :stations, :parking

  def initialize(blocks_x, blocks_y, seed: 1234)
    @blocks_x = blocks_x
    @blocks_y = blocks_y
    @width  = blocks_x * PERIOD + ROAD
    @height = blocks_y * PERIOD + ROAD
    @rng = Random.new(seed)
    @kind = Array.new(@height) { Array.new(@width, :road) }
    @owner = Array.new(@height) { Array.new(@width) } # bâtiment occupant chaque case
    @buildings = []
    @stations = []
    @parking = [] # places de parking : [x, y, angle] (px monde)
    @stall_lines = {} # cases du parking avec une ligne blanche sur leur bord gauche
    build_river
    @blocks_y.times do |bj|
      @blocks_x.times do |bi|
        next unless block?(bi, bj)

        special = SPECIAL_BLOCKS[[bi, bj]]
        special ? build_special(special, *block_origin(bi, bj)) : build_block(bi, bj, *block_origin(bi, bj))
      end
    end
  end

  # :road, :sidewalk, :park, :building, :water, :plaza (parvis), :lot
  # (parking, cour de la station) ou :outside hors de la carte
  def kind(tx, ty)
    return :outside unless inside?(tx, ty)

    @kind[ty][tx]
  end

  def road?(tx, ty) = kind(tx, ty) == :road
  def water?(tx, ty) = kind(tx, ty) == :water

  # Hauteur du sol d'une case (px monde).
  def height_at(tx, ty)
    case kind(tx, ty)
    when :road, :outside then 0.0
    when :water then -WATER_DEPTH
    else CURB_H
    end
  end

  # Hauteur du sol en un point monde (pixels).
  def ground_z(x, y) = height_at((x / Config::TILE).floor, (y / Config::TILE).floor)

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

  # Ligne de place de parking sur le bord gauche de cette case ?
  def stall_line?(tx, ty) = @stall_lines.key?([tx, ty])

  # Ce pont (route verticale kx) traverse-t-il la rivière ?
  def bridge?(kx) = BRIDGES.include?(kx)

  # Cette case est-elle sur un pont (chaussée ou trottoir au-dessus de l'eau) ?
  def on_bridge?(tx, ty)
    y0 = river_y0
    return false unless ty >= y0 + QUAY && ty < y0 + BLOCK - QUAY

    BRIDGES.any? { |kx| tx.between?(kx * PERIOD - 1, kx * PERIOD + ROAD) }
  end

  # Première rangée de cases de la rivière (promenade du quai nord).
  def river_y0 = block_origin(0, RIVER_ROW)[1]

  # Un vrai pâté (pas la rivière, pas hors de la grille) ?
  def block?(bi, bj) = bi.between?(0, @blocks_x - 1) && bj.between?(0, @blocks_y - 1) && bj != RIVER_ROW

  # Coin nord-ouest du pâté (bi, bj), trottoir compris, en cases.
  def block_origin(bi, bj) = [bi * PERIOD + ROAD, bj * PERIOD + ROAD]

  # Chaque pâté : coin nord-ouest (en cases).
  def each_block
    @blocks_y.times do |bj|
      @blocks_x.times { |bi| yield(*block_origin(bi, bj)) if block?(bi, bj) }
    end
  end

  # Centre du carrefour (kx, ky), en pixels monde.
  def intersection_center(kx, ky)
    t = Config::TILE
    [(kx * PERIOD + ROAD / 2.0) * t, (ky * PERIOD + ROAD / 2.0) * t]
  end

  def intersection?(kx, ky) = kx.between?(0, @blocks_x) && ky.between?(0, @blocks_y)

  # Une route part-elle du carrefour (kx, ky) dans la direction (dx, dy) ?
  def link?(kx, ky, dx, dy)
    return false unless intersection?(kx, ky) && intersection?(kx + dx, ky + dy)
    return true if dy.zero?

    [ky, ky + dy].min != RIVER_ROW || bridge?(kx) # au-dessus de l'eau : seulement les ponts
  end

  # Directions des routes qui partent d'un carrefour.
  def arms(kx, ky) = DIRS.select { |dx, dy| link?(kx, ky, dx, dy) }

  private

  def inside?(tx, ty) = tx >= 0 && ty >= 0 && tx < @width && ty < @height

  # La rivière : promenade de chaque côté, l'eau au milieu, et les ponts
  # (chaussée + un trottoir de chaque côté).
  def build_river
    y0 = river_y0
    fill(0, y0, @width, BLOCK, :water)
    fill(0, y0, @width, QUAY, :sidewalk)
    fill(0, y0 + BLOCK - QUAY, @width, QUAY, :sidewalk)
    BRIDGES.each do |kx|
      x = kx * PERIOD
      fill(x - 1, y0, ROAD + 2, BLOCK, :sidewalk)
      fill(x, y0, ROAD, BLOCK, :road)
    end
  end

  def build_block(bi, bj, x0, y0)
    fill(x0, y0, BLOCK, BLOCK, :sidewalk)
    ix = x0 + SIDEWALK
    iy = y0 + SIDEWALK
    south = bj > RIVER_ROW # rive sud : quartiers plus bas, plus de parcs
    r = @rng.rand
    first = @buildings.size
    if r < (south ? 0.2 : 0.08)
      fill(ix, iy, INNER, INNER, :park)
    elsif r < 0.33
      add_building(ix, iy, INNER, INNER)
    elsif r < 0.63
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
    adjust_heights(@buildings[first..], south)
  end

  # Rive nord : centre-ville plus haut ; rive sud : immeubles bas. Les petits
  # immeubles bas ont parfois un commerce en bas (avec son enseigne).
  def adjust_heights(list, south)
    list.each do |b|
      b.floors += south ? -1 : 1
      b.floors = b.floors.clamp(2, 9)
      b.shop = SHOPS.sample(random: @rng) if b.floors <= 4 && b.tw * b.th <= 49 && @rng.rand < 0.45
    end
  end

  # Pâtés particuliers, dessinés à la main.
  def build_special(kind, x0, y0)
    fill(x0, y0, BLOCK, BLOCK, :sidewalk)
    ix = x0 + SIDEWALK
    iy = y0 + SIDEWALK
    t = Config::TILE
    case kind
    when :market # supermarché au nord, parking au sud (places contre le magasin)
      add_building(ix, iy, INNER, 6, style: :market, floors: 2, shop: :supermarche)
      fill(ix, iy + 6, INNER, INNER - 6, :lot)
      (0..INNER).step(2) { |i| 3.times { |dy| @stall_lines[[ix + i, iy + 6 + dy]] = true } }
      [1, 3, 7, 11].each { |i| @parking << [(ix + i) * t, (iy + 6) * t + 24, 0] }
    when :hospital # parvis au nord, grand bâtiment blanc derrière
      fill(ix, iy, INNER, 4, :plaza)
      add_building(ix, iy + 4, INNER, 8, style: :hospital, floors: 6, shop: :hopital)
    when :station # cour avec l'auvent et les pompes, boutique et garage au fond
      fill(ix, iy, INNER, 8, :lot)
      @stations << Station.new(ix, iy, INNER, 8)
      add_building(ix, iy + 8, 7, 4, style: :kiosk, floors: 1, shop: :boutique)
      add_building(ix + 7, iy + 8, 5, 4, style: :brick, floors: 2, shop: :garage)
    end
  end

  def add_building(tx, ty, tw, th, style: nil, floors: nil, shop: nil)
    # Les grands bâtiments ont plus de chances d'être hauts.
    floors ||= @rng.rand(2..4) + (tw * th > 50 ? @rng.rand(0..3) : 0)
    style ||= ROOF_STYLES.sample(random: @rng)
    b = Building.new(tx, ty, tw, th, style, floors, shop)
    @buildings << b
    fill(tx, ty, tw, th, :building)
    th.times { |dy| tw.times { |dx| @owner[ty + dy][tx + dx] = b } }
  end

  def fill(tx, ty, tw, th, kind)
    th.times do |dy|
      tw.times { |dx| @kind[ty + dy][tx + dx] = kind if inside?(tx + dx, ty + dy) }
    end
  end
end
