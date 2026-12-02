require_relative "config"

# Plan de la ville, inspiré des villes américaines : une grille de rues,
# mais des pâtés de tailles différentes, une avenue plus large (2 x 2 voies
# et terre-plein central), une grande diagonale (comme Broadway) qui coupe
# des pâtés en triangles, un grand parc fait de deux pâtés réunis, et un
# fleuve (une rangée de pâtés remplacée par l'eau) traversé par des ponts.
#
# Colonnes de la grille : la route verticale kx (0..blocks_x) commence à la
# case col_x(kx) et fait col_w(kx) cases de large ; entre deux routes, les
# pâtés de la colonne bi font COL_BLOCKS[bi] cases (trottoirs compris).
# Pareil pour les rangées (row_y, row_h, ROW_BLOCKS).
#
# Carrefours : (kx, ky) ; deux carrefours voisins sont reliés par un
# tronçon de route (link?), horizontal, vertical ou en diagonale.
#
# Hauteur du sol : la route est à 0, les trottoirs (et l'intérieur des
# pâtés) un peu plus haut, l'eau en contrebas des quais.
class City
  ROAD     = 6  # largeur d'une route ordinaire (2 voies de 3 cases)
  SIDEWALK = 2  # largeur du trottoir autour d'un pâté

  # Taille des pâtés, trottoirs compris (colonnes bi, rangées bj). Entre les
  # carrefours de la diagonale (colonnes 1 à 5, rangées 0 à 4), l'écart doit
  # rester le même pour qu'elle passe par les carrefours (ici 26 cases :
  # les rangées 1 et 2 sont plus courtes, l'avenue est plus large).
  COL_BLOCKS = [16, 20, 20, 20, 20, 24, 16].freeze
  ROW_BLOCKS = [20, 16, 16, 20, 16, 22, 14].freeze

  AVENUE_ROW = 2  # la route horizontale ky = 2 est une avenue
  AVENUE_W   = 14 # 2 x 2 voies de 3 cases + terre-plein de 2 cases
  MEDIAN     = 2

  # Grande diagonale : de carrefour en carrefour, en pas de (+1, +1).
  DIAGONAL = [[1, 0], [5, 4]].freeze
  DIAG_W   = 6  # largeur de sa chaussée (cases)
  DIAG_WALK = 2 # trottoirs de chaque côté (cases)

  # Pâtés réunis en un seul (la route entre les deux disparaît) : grand parc.
  MERGED = [[2, 6], [3, 6]].freeze

  CURB_H      = 2.0  # hauteur des trottoirs (px monde)
  WATER_DEPTH = 16.0 # l'eau est 16 px sous la route
  QUAY        = 2    # largeur de la promenade des quais (cases)

  RIVER_ROW = 4      # rangée de pâtés occupée par la rivière
  BRIDGES   = [2, 5].freeze # routes verticales (kx) qui la traversent

  # Pâtés à part : supermarché, hôpital, station-service.
  SPECIAL_BLOCKS = { [5, 3] => :market, [5, 5] => :hospital, [1, 5] => :station }.freeze

  ROOF_STYLES = %i[concrete tar brick beige slate copper].freeze

  # Petits commerces (enseigne au-dessus des vitrines).
  SHOPS = %i[boulangerie pharmacie cafe tabac presse fleuriste].freeze

  # Directions des routes depuis un carrefour (pas dans la grille).
  DIRS = [[0, -1], [1, 0], [0, 1], [-1, 0]].freeze # nord, est, sud, ouest

  # floors : nombre d'étages (la hauteur vient de là) ; shop : commerce
  # (enseigne) ou nil.
  Building = Struct.new(:tx, :ty, :tw, :th, :style, :floors, :shop)

  # Un pâté : colonnes bi0..bi1 et rangées bj0..bj1 de la grille (plus d'une
  # pour un pâté réuni), rectangle en cases (trottoirs compris), et genre :
  # :normal, :park, :cut (coupé par la diagonale) ou un pâté particulier.
  Block = Struct.new(:bi0, :bj0, :bi1, :bj1, :tx, :ty, :tw, :th, :kind) do
    def walkable? = kind != :cut # les piétons ne font pas le tour des pâtés coupés
  end

  # Station-service : la cour (cases), sous l'auvent et avec les pompes.
  Station = Struct.new(:tx, :ty, :tw, :th)

  attr_reader :width, :height, :blocks_x, :blocks_y, :buildings, :stations, :parking, :blocks

  def initialize(blocks_x = COL_BLOCKS.size, blocks_y = ROW_BLOCKS.size, seed: 1234)
    @blocks_x = blocks_x
    @blocks_y = blocks_y
    @col_x = axis_starts(COL_BLOCKS) { |k| ROAD }
    @row_y = axis_starts(ROW_BLOCKS) { |k| k == AVENUE_ROW ? AVENUE_W : ROAD }
    @width  = @col_x.last + col_w(blocks_x)
    @height = @row_y.last + row_h(blocks_y)
    @col_of = tile_index(@col_x, @width) { |k| col_w(k) }
    @row_of = tile_index(@row_y, @height) { |k| row_h(k) }
    @rng = Random.new(seed)
    @kind = Array.new(@height) { Array.new(@width, :road) }
    @owner = Array.new(@height) { Array.new(@width) } # bâtiment occupant chaque case
    @buildings = []
    @stations = []
    @parking = [] # places de parking : [x, y, angle] (px monde)
    @stall_lines = {} # cases du parking avec une ligne blanche sur leur bord gauche
    @diag_links = {}
    @cut = {} # pâté (bi, bj) -> segment de la diagonale qui le traverse
    setup_diagonal
    build_river
    build_blocks
    carve_diagonal
    build_median
  end

  # ------------------------------------------------------------ géométrie

  def col_x(kx) = @col_x[kx]
  def row_y(ky) = @row_y[ky]
  def col_w(_kx) = ROAD
  def row_h(ky) = ky == AVENUE_ROW ? AVENUE_W : ROAD

  # Numéro de la route verticale (horizontale) qui passe sur cette colonne
  # (rangée) de cases, ou nil.
  def col_at(tx) = tx.between?(0, @width - 1) ? @col_of[tx] : nil
  def row_at(ty) = ty.between?(0, @height - 1) ? @row_of[ty] : nil

  # :road, :sidewalk, :park, :building, :water, :plaza (parvis, place),
  # :lot (parking, cour de station), :median (terre-plein) ou :outside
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
  # (les deux à la fois = carrefour ; aucune des deux : la diagonale)
  def vertical_road?(tx, _ty)   = !col_at(tx).nil?
  def horizontal_road?(_tx, ty) = !row_at(ty).nil?

  # Ce pont (route verticale kx) traverse-t-il la rivière ?
  def bridge?(kx) = BRIDGES.include?(kx)

  # Cette case est-elle sur un pont (chaussée ou trottoir au-dessus de l'eau) ?
  def on_bridge?(tx, ty)
    y0 = river_y0
    return false unless ty >= y0 + QUAY && ty < y0 + ROW_BLOCKS[RIVER_ROW] - QUAY

    BRIDGES.any? { |kx| tx.between?(col_x(kx) - 1, col_x(kx) + col_w(kx)) }
  end

  # Première rangée de cases de la rivière (promenade du quai nord).
  def river_y0 = block_origin(0, RIVER_ROW)[1]
  def river_h = ROW_BLOCKS[RIVER_ROW]

  # Ligne de place de parking sur le bord gauche de cette case ?
  def stall_line?(tx, ty) = @stall_lines.key?([tx, ty])

  # Le pâté (bi, bj), ou nil (rivière, hors de la grille).
  def block(bi, bj) = @blocks[[bi, bj]]
  def block?(bi, bj) = !block(bi, bj).nil?

  # Coin nord-ouest de la case (bi, bj) de la grille, trottoir compris (en cases).
  def block_origin(bi, bj) = [col_x(bi) + col_w(bi), row_y(bj) + row_h(bj)]

  # Chaque pâté (une seule fois, même réuni).
  def each_block(&) = @blocks.values.uniq.each(&)

  # Centre du carrefour (kx, ky), en pixels monde.
  def intersection_center(kx, ky)
    t = Config::TILE
    [(col_x(kx) + col_w(kx) / 2.0) * t, (row_y(ky) + row_h(ky) / 2.0) * t]
  end

  def intersection?(kx, ky) = kx.between?(0, @blocks_x) && ky.between?(0, @blocks_y)

  # Demi-largeurs du carrefour (px) : en x (route verticale), en y (horizontale).
  def half_x(kx) = col_w(kx) * Config::TILE / 2.0
  def half_y(ky) = row_h(ky) * Config::TILE / 2.0

  # Distance (px) entre le centre du carrefour et l'entrée d'une branche :
  # le bord du carrefour pour une rue droite ; pour la diagonale, là où toute
  # sa chaussée a fini de traverser les deux rues droites.
  def entry_dist(kx, ky, dx, dy)
    hx = half_x(kx)
    hy = half_y(ky)
    return hx if dy.zero?
    return hy if dx.zero?

    ax, ay = intersection_center(kx, ky)
    bx, by = intersection_center(kx + dx, ky + dy)
    len = Math.hypot(bx - ax, by - ay)
    ux = (bx - ax) / len
    uy = (by - ay) / len
    w = diag_half
    s = 0.0
    s += 2 until (-w..w).step(8).all? { |v| (ux * s - uy * v).abs > hx && (uy * s + ux * v).abs > hy }
    s
  end

  # Une route part-elle du carrefour (kx, ky) dans la direction (dx, dy) ?
  # (dx, dy) : pas dans la grille, (±1, ±1) pour la diagonale.
  def link?(kx, ky, dx, dy)
    return false unless intersection?(kx, ky) && intersection?(kx + dx, ky + dy)
    return @diag_links.key?(link_key(kx, ky, dx, dy)) if dx != 0 && dy != 0
    return false if dx.zero? && MERGED_GAPS.include?([kx, [ky, ky + dy].min])
    return true if dy.zero?

    [ky, ky + dy].min != RIVER_ROW || bridge?(kx) # au-dessus de l'eau : seulement les ponts
  end

  # Routes verticales coupées par les pâtés réunis : [kx, rangée].
  MERGED_GAPS = MERGED.each_cons(2).map { |(a, j), (b, _)| [[a, b].max, j] }.freeze

  # Directions des routes qui partent d'un carrefour.
  ALL_DIRS = (DIRS + [[1, 1], [-1, -1], [1, -1], [-1, 1]]).freeze
  def arms(kx, ky) = ALL_DIRS.select { |dx, dy| link?(kx, ky, dx, dy) }

  # Largeur de la chaussée d'un tronçon (px), terre-plein compris, et
  # largeur du terre-plein, nombre de voies dans chaque sens.
  def road_width(kx, ky, dx, dy)
    t = Config::TILE
    if dx != 0 && dy != 0 then DIAG_W * t
    elsif dy.zero? then row_h(ky) * t
    else col_w(kx) * t
    end
  end

  def avenue?(ky, dx, dy) = dy.zero? && dx != 0 && ky == AVENUE_ROW
  def lanes(ky, dx, dy) = avenue?(ky, dx, dy) ? 2 : 1
  def median_width(ky, dx, dy) = avenue?(ky, dx, dy) ? MEDIAN * Config::TILE : 0

  # ---------------------------------------------------------- diagonale

  # Segments de la diagonale : [[x0, y0], [x1, y1], pâté traversé] (px).
  def diagonal_segments
    @cut.map do |(bi, bj), (a, b)|
      [intersection_center(*a), intersection_center(*b), block(bi, bj)]
    end
  end

  # Distance (px) d'un point à l'axe de la diagonale (le plus proche des
  # segments), ou l'infini s'il n'y en a pas à proximité.
  def diag_dist(x, y)
    diagonal_segments.map { |a, b, _| seg_dist(x, y, a, b) }.min || Float::INFINITY
  end

  def diag_half = DIAG_W * Config::TILE / 2.0
  def diag_corridor = diag_half + DIAG_WALK * Config::TILE

  private

  def inside?(tx, ty) = tx >= 0 && ty >= 0 && tx < @width && ty < @height

  # Débuts des routes le long d'un axe (cases) : route 0, pâté 0, route 1...
  def axis_starts(blocks)
    starts = []
    x = 0
    (0..blocks.size).each do |k|
      starts << x
      x += yield(k)
      x += blocks[k] if k < blocks.size
    end
    starts
  end

  # Case -> numéro de la route qui la couvre (ou nil).
  def tile_index(starts, size)
    idx = Array.new(size)
    starts.each_with_index { |s, k| yield(k).times { |i| idx[s + i] = k if s + i < size } }
    idx
  end

  def link_key(kx, ky, dx, dy) = [[kx, ky], [kx + dx, ky + dy]].sort

  def seg_dist(x, y, a, b)
    vx = b[0] - a[0]
    vy = b[1] - a[1]
    t = (((x - a[0]) * vx + (y - a[1]) * vy) / (vx * vx + vy * vy)).clamp(0.0, 1.0)
    Math.hypot(x - a[0] - vx * t, y - a[1] - vy * t)
  end

  def setup_diagonal
    (a, b) = DIAGONAL
    kx, ky = a
    while [kx, ky] != b
      @diag_links[link_key(kx, ky, 1, 1)] = true
      @cut[[kx, ky]] = [[kx, ky], [kx + 1, ky + 1]] # le pâté au sud-est du carrefour
      kx += 1
      ky += 1
    end
  end

  # La rivière : promenade de chaque côté, l'eau au milieu, et les ponts
  # (chaussée + un trottoir de chaque côté).
  def build_river
    y0 = river_y0
    h = river_h
    fill(0, y0, @width, h, :water)
    fill(0, y0, @width, QUAY, :sidewalk)
    fill(0, y0 + h - QUAY, @width, QUAY, :sidewalk)
    BRIDGES.each do |kx|
      x = col_x(kx)
      fill(x - 1, y0, col_w(kx) + 2, h, :sidewalk)
      fill(x, y0, col_w(kx), h, :road)
    end
  end

  def build_blocks
    @blocks = {}
    merged_first, merged_last = MERGED
    @blocks_y.times do |bj|
      next if bj == RIVER_ROW

      @blocks_x.times do |bi|
        next if @blocks.key?([bi, bj])

        bi1 = bi
        bi1 = merged_last[0] if [bi, bj] == merged_first
        tx, ty = block_origin(bi, bj)
        tw = col_x(bi1 + 1) - tx
        th = ROW_BLOCKS[bj]
        special = SPECIAL_BLOCKS[[bi, bj]]
        kind = if bi1 != bi then :big_park
               elsif @cut.key?([bi, bj]) then :cut
               else special || :normal
               end
        b = Block.new(bi, bj, bi1, bj, tx, ty, tw, th, kind)
        (bi..bi1).each { |i| @blocks[[i, bj]] = b }
        fill(tx, ty, tw, th, :sidewalk)
        case kind
        when :normal then build_normal(b)
        when :cut then build_cut(b)
        when :big_park then build_big_park(b)
        else build_special(b)
        end
      end
    end
  end

  # Intérieur d'un pâté (sans le trottoir) : [x, y, largeur, hauteur] en cases.
  def interior(b) = [b.tx + SIDEWALK, b.ty + SIDEWALK, b.tw - SIDEWALK * 2, b.th - SIDEWALK * 2]

  def build_normal(b)
    ix, iy, iw, ih = interior(b)
    south = b.bj0 > RIVER_ROW # rive sud : quartiers plus bas, plus de parcs
    if @rng.rand < (south ? 0.18 : 0.07)
      b.kind = :park
      fill(ix, iy, iw, ih, :park)
      return
    end
    first = @buildings.size
    split(ix, iy, iw, ih, 0)
    adjust_heights(@buildings[first..], south)
  end

  # Découpe un rectangle en immeubles : les grands rectangles sont coupés en
  # deux (du côté le plus long), parfois on garde un grand immeuble.
  def split(x, y, w, h, depth)
    big = w > 9 || h > 9
    if big && (depth < 1 || @rng.rand < 0.7) && depth < 3
      if w >= h
        cut = (w * @rng.rand(0.38..0.62)).round.clamp(4, w - 4)
        split(x, y, cut, h, depth + 1)
        split(x + cut, y, w - cut, h, depth + 1)
      else
        cut = (h * @rng.rand(0.38..0.62)).round.clamp(4, h - 4)
        split(x, y, w, cut, depth + 1)
        split(x, y + cut, w, h - cut, depth + 1)
      end
    else
      add_building(x, y, w, h)
    end
  end

  # Rive nord : centre-ville plus haut ; rive sud : immeubles bas. Les petits
  # immeubles bas ont parfois un commerce en bas (avec son enseigne).
  def adjust_heights(list, south)
    list.each do |b|
      b.floors += south ? -1 : 1
      b.floors = b.floors.clamp(2, 9)
      b.shop = SHOPS.sample(random: @rng) if b.floors <= 4 && b.tw * b.th <= 60 && @rng.rand < 0.45
    end
  end

  # Pâté coupé par la diagonale : deux triangles. Dans chacun, des immeubles
  # en escalier, adossés au coin opposé à la diagonale ; le reste est une place.
  def build_cut(b)
    ix, iy, iw, ih = interior(b)
    fill(ix, iy, iw, ih, :plaza)
    a, c = @cut[[b.bi0, b.bj0]].map { |k| intersection_center(*k) }
    t = Config::TILE
    clear = diag_half + 26 # (le trottoir de la diagonale passe aussi devant les façades)
    # coins libres : nord-est et sud-ouest (la diagonale va du nord-ouest au sud-est)
    [[ix + iw, iy, -1, 1], [ix, iy + ih, 1, -1]].each do |cx, cy, sx, sy|
      fits = lambda do |w, h, ox = 0, oy = 0|
        x0 = cx + sx * ox
        y0 = cy + sy * oy
        x1 = x0 + sx * w
        y1 = y0 + sy * h
        [[x0, y0], [x1, y0], [x0, y1], [x1, y1]].all? { |px, py| seg_dist(px * t, py * t, a, c) >= clear }
      end
      best = nil
      (3..iw).each { |w| (3..ih).each { |h| best = [w, h] if fits.(w, h) && (best.nil? || w * h > best[0] * best[1]) } }
      next unless best

      w0, h0 = best
      rects = [[0, 0, w0, h0]]
      # deux marches de plus : le long de chaque côté du coin
      w2 = (3..iw - w0).select { |w| fits.(w, 3, w0, 0) }.max
      rects << [w0, 0, w2, (3..h0).select { |h| fits.(w2, h, w0, 0) }.max] if w2
      h3 = (3..ih - h0).select { |h| fits.(3, h, 0, h0) }.max
      rects << [0, h0, (3..w0).select { |w| fits.(w, h3, 0, h0) }.max, h3] if h3
      first = @buildings.size
      rects.each do |ox, oy, w, h|
        x = sx.positive? ? cx + ox : cx - ox - w
        y = sy.positive? ? cy + oy : cy - oy - h
        add_building(x, y, w, h)
      end
      adjust_heights(@buildings[first..], false)
    end
  end

  # Grand parc (deux pâtés réunis) avec un bassin au milieu.
  def build_big_park(b)
    ix, iy, iw, ih = interior(b)
    fill(ix, iy, iw, ih, :park)
    pw = iw / 3
    ph = ih / 3
    fill(ix + (iw - pw) / 2, iy + (ih - ph) / 2, pw, ph, :water)
  end

  # Pâtés particuliers, dessinés à la main.
  def build_special(b)
    ix, iy, iw, ih = interior(b)
    t = Config::TILE
    case b.kind
    when :market # supermarché au nord, parking au sud (places contre le magasin)
      add_building(ix, iy, iw, 6, style: :market, floors: 2, shop: :supermarche)
      fill(ix, iy + 6, iw, ih - 6, :lot)
      (0..iw).step(2) { |i| 3.times { |dy| @stall_lines[[ix + i, iy + 6 + dy]] = true } }
      [1, 3, 7, 11, 15].each { |i| @parking << [(ix + i) * t, (iy + 6) * t + 24, 0] if i < iw }
    when :hospital # parvis au nord, grand bâtiment blanc derrière
      fill(ix, iy, iw, 4, :plaza)
      add_building(ix, iy + 4, iw, ih - 4, style: :hospital, floors: 6, shop: :hopital)
    when :station # cour avec l'auvent et les pompes, boutique et garage au fond
      fill(ix, iy, iw, ih - 4, :lot)
      @stations << Station.new(ix, iy, iw, ih - 4)
      add_building(ix, iy + ih - 4, 7, 4, style: :kiosk, floors: 1, shop: :boutique)
      add_building(ix + 7, iy + ih - 4, iw - 7, 4, style: :brick, floors: 2, shop: :garage)
    end
  end

  # La diagonale : les cases du pâté qui touchent sa chaussée deviennent de
  # la route (elle est dessinée par-dessus, droite, voir GLWorld).
  def carve_diagonal
    t = Config::TILE
    reach = diag_half + t * 0.71 # la case touche la chaussée (demi-diagonale d'une case)
    diagonal_segments.each do |a, c, b|
      b.th.times do |dy|
        b.tw.times do |dx|
          tx = b.tx + dx
          ty = b.ty + dy
          @kind[ty][tx] = :road if seg_dist((tx + 0.5) * t, (ty + 0.5) * t, a, c) < reach
        end
      end
    end
  end

  # Terre-plein central de l'avenue (herbe, surélevé), coupé aux carrefours,
  # aux passages piétons et là où passe la diagonale.
  def build_median
    t = Config::TILE
    y = row_y(AVENUE_ROW) + (AVENUE_W - MEDIAN) / 2
    @width.times do |tx|
      next if col_at(tx) || col_at(tx - 1) || col_at(tx + 1) # carrefour, passage piéton

      MEDIAN.times do |dy|
        next if diag_dist((tx + 0.5) * t, (y + dy + 0.5) * t) < diag_half + 20

        @kind[y + dy][tx] = :median
      end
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
