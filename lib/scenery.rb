require_relative "textures"

# Mobilier urbain : lampadaires, arbres, bancs, cabines téléphoniques et feux
# tricolores (placement, collisions, cycle des feux, poteaux arrachés).
# Le dessin en 3D est fait par OpenGL (voir gl/world_mesh.rb et gl/gl_world.rb).
class Scenery
  # sprite : image de l'arbre entier (toujours face à la caméra)
  # pit : image de la fosse d'herbe au pied (arbres du trottoir), ou nil
  Tree  = Struct.new(:x, :y, :scale, :sprite, :pit)
  # fallen : angle de chute (degrés) une fois arraché, nil s'il est debout
  # fall_t : secondes écoulées depuis l'arrachage (animation de la chute)
  Lamp  = Struct.new(:x, :y, :dx, :dy, :fallen, :fall_t) # (dx, dy) : direction de la route
  Bench = Struct.new(:x, :y, :dx, :dy)      # (dx, dy) : direction où l'on regarde
  Booth = Struct.new(:x, :y, :dx, :dy) # téléphone public ; (dx, dy) : côté de l'appareil
  # face : direction vers laquelle les feux sont tournés (vers les voitures
  # qui arrivent) ; axis : :ns, :ew ou :diag ; phases : 2, ou 3 avec la diagonale
  Light = Struct.new(:x, :y, :fx, :fy, :axis, :offset, :phases, :fallen, :fall_t)
  # Panneau : (fx, fy) direction vers laquelle il est tourné ; kind : :stop,
  # :crossing (passage piétons) ou :limit50
  Sign  = Struct.new(:x, :y, :fx, :fy, :kind, :fallen, :fall_t)
  # Station-service : îlot (bordure surélevée, rectangle en px) avec son
  # pilier, pompe à essence, auvent (rectangle), totem des prix tourné vers (fx, fy).
  Island = Struct.new(:x0, :y0, :x1, :y1) do
    def x = (x0 + x1) / 2.0 # centre
    def y = (y0 + y1) / 2.0
  end
  Pump   = Struct.new(:x, :y)
  Canopy = Struct.new(:x0, :y0, :x1, :y1) do
    def x = (x0 + x1) / 2.0
    def y = (y0 + y1) / 2.0
  end
  Totem  = Struct.new(:x, :y, :fx, :fy)

  FALL_TIME = 0.6 # durée de la chute d'un poteau arraché (secondes)

  BREAK_SPEED = 55.0 # vitesse (px/s) à partir de laquelle une voiture arrache un poteau
  BREAK_SLOW  = 0.85 # vitesse conservée par la voiture

  POLE_H   = 30.0 # hauteur des lampadaires
  ARM_LEN  = 7.0
  TRUNK_R  = 3.0  # rayons de collision
  POLE_R   = 2.0

  # Distance à la bordure du trottoir (le trottoir fait 32 px de large).
  CURB_LAMP  = 5
  CURB_TREE  = 9
  PIT_SIZE   = [18, 14] # fosse d'arbre : le long de la rue x en travers (px)
  CURB_BENCH = 25 # en retrait, contre les façades
  CURB_BOOTH = 24

  # Feux : cycle commun, décalé d'un carrefour à l'autre.
  #   0 - 6 s : vert nord-sud | 6 - 7,5 : orange | 7,5 - 8,5 : tout rouge
  #   puis la même chose pour l'axe est-ouest.
  LIGHT_CYCLE = 17.0
  LIGHT_POLE_H = 18.0
  LIGHT_HEAD = [18.0, 28.0] # hauteur bas / haut du boîtier
  SIGN_POLE = 12.0 # hauteur du bas de la plaque des panneaux
  CANOPY_Z = [26.0, 30.0] # auvent de la station : dessous / dessus

  attr_reader :fallen_list # tous les poteaux arrachés depuis le début (pour OpenGL)
  attr_reader :items, :broken # broken : [[x, y]] poteaux arrachés à cette image (son)
  attr_reader :glow_points # lumières fixes de la nuit (auvents) : [x, y, z, portée]

  def initialize(city, seed: 1234)
    @city = city
    @rng = Random.new(seed + 555)
    @time = 0.0
    @tree_sprites = Array.new(6) { |i| Textures.tree_sprite(seed + i) }
    # fosses d'arbre, allongées dans le sens de la rue (horizontale / verticale)
    @tree_pits = { h: Textures.tree_pit(*PIT_SIZE, seed), v: Textures.tree_pit(*PIT_SIZE.reverse, seed + 1) }
    @round_shadow = Textures.blob_shadow(16, 16) # étirée sous chaque objet
    @bench = Textures.bench_parts
    @booth = Textures.payphone_parts
    @lamp_head = Textures.lamp_head
    @light_faces = %i[red yellow green].to_h { |s| [s, Textures.light_face(s)] }
    @light_tops = {}
    @sign_plates = %i[stop crossing limit50].to_h do |kind|
      [kind, %i[front back].to_h { |side| [side, Textures.sign_plate(kind, side)] }]
    end
    @items = []
    @obstacles = Hash.new { |h, k| h[k] = [] } # case -> [[x, y, rayon, objet], ...]
    @broken = []
    @fallen_list = []
    @glow_points = []
    place_street_furniture
    place_quays
    place_diagonal
    place_median
    place_traffic_lights
    place_parks
    place_stations
    place_plazas
  end

  # Hauteur du sol en un point (trottoirs surélevés).
  def ground_z(x, y) = @city.ground_z(x, y)

  # Images du mobilier (pour le rendu OpenGL).
  def art
    { round_shadow: @round_shadow, bench: @bench, booth: @booth,
      lamp_head: @lamp_head, light_faces: @light_faces, sign_plates: @sign_plates }
  end

  # Dessus d'un feu, avec la couleur allumée du côté de la face.
  def light_top(side, state)
    @light_tops[[side, state]] ||= Textures.light_top(side, state)
  end

  # Toutes les images dessinées à chaque image (à ranger d'avance dans l'atlas).
  def sprite_images
    tops = %i[north south east west].product(%i[red yellow green]).map { |side, state| light_top(side, state) }
    @tree_sprites + [@lamp_head] + @light_faces.values + tops + @sign_plates.values.flat_map(&:values)
  end

  # Feux aux carrefours d'au moins quatre branches. Aux carrefours en T
  # (tour de la ville, quais, bout du grand parc), un STOP pour la rue qui
  # arrive (l'autre axe a la priorité) ; rien dans les virages.
  def lights_at?(kx, ky) = @city.arms(kx, ky).size >= 4

  # Axe (:ns ou :ew) qui doit marquer l'arrêt au STOP, ou nil.
  def stop_axis(kx, ky)
    arms = @city.arms(kx, ky)
    return nil unless arms.size == 3 && (arms - City::DIRS).empty?

    missing = City::DIRS - arms
    missing.first[0].zero? ? :ns : :ew
  end

  # Axe des feux pour une direction : :ns, :ew ou :diag.
  def self.axis_of(dx, dy) = dx.zero? ? :ns : (dy.zero? ? :ew : :diag)

  # Nombre de phases des feux d'un carrefour (3 si la diagonale y passe).
  def phases(kx, ky) = @city.arms(kx, ky).any? { |dx, dy| dx != 0 && dy != 0 } ? 3 : 2

  def update(dt)
    @time += dt
    @fallen_list.each { |it| it.fall_t += dt if it.fall_t < FALL_TIME }
  end

  # Inclinaison d'un poteau arraché : 0 = debout, 90 = couché (degrés).
  # Il accélère en tombant (comme un objet qui bascule sous son poids).
  def tilt(item)
    t = (item.fall_t / FALL_TIME).clamp(0.0, 1.0)
    90.0 * t * t
  end

  # État d'un feu : :green, :yellow ou :red, pour un axe (:ns, :ew, :diag).
  # Chaque axe a son tour : 6 s de vert, 1,5 s d'orange, 1 s tout rouge.
  PHASE = LIGHT_CYCLE / 2
  PHASE_ORDER = { ns: 0, ew: 1, diag: 2 }.freeze

  def light_state(axis, offset = 0.0, phases = 2)
    cycle = PHASE * phases
    t = (@time + offset - PHASE_ORDER.fetch(axis) * PHASE) % cycle
    return :green if t < 6.0
    return :yellow if t < 7.5

    :red
  end

  # État du feu d'un carrefour (kx, ky = indices du carrefour dans la grille).
  def intersection_state(kx, ky, axis) = light_state(axis, intersection_offset(kx, ky), phases(kx, ky))

  def intersection_offset(kx, ky) = (kx * 3 + ky * 5) % LIGHT_CYCLE

  # Collision : le point est-il dans un obstacle ?
  def solid_at?(x, y)
    t = Config::TILE
    @obstacles.fetch([(x / t).floor, (y / t).floor], nil)&.any? do |ox, oy, r|
      (x - ox)**2 + (y - oy)**2 <= r * r
    end || false
  end

  # Obstacles proches d'un point (pour la carrosserie des voitures).
  def obstacles_near(x, y, radius)
    t = Config::TILE
    tx0 = ((x - radius) / t).floor
    tx1 = ((x + radius) / t).floor
    ty0 = ((y - radius) / t).floor
    ty1 = ((y + radius) / t).floor
    found = []
    (ty0..ty1).each { |ty| (tx0..tx1).each { |tx| found.concat(@obstacles.fetch([tx, ty], [])) } }
    found.uniq
  end

  # Les voitures rapides arrachent les lampadaires et les feux qu'elles
  # vont toucher (testé AVANT de bouger les voitures, pour qu'elles ne
  # rebondissent pas dessus).
  def smash(cars, dt)
    @broken.clear
    cars.each do |car|
      v = Math.hypot(car.vx, car.vy)
      next if v < BREAK_SPEED

      reach = v * dt + 3
      obstacles_near(car.x, car.y, car.length).each do |ox, oy, r, item|
        next unless item.is_a?(Lamp) || item.is_a?(Light) || item.is_a?(Sign)
        next if item.fallen
        next unless car.contains?(ox, oy, r + reach) # touché à la prochaine image

        knock_down(item, car)
        car.damage(4.0)
        car.vx *= BREAK_SLOW
        car.vy *= BREAK_SLOW
      end
    end
  end

  private

  # Le poteau tombe dans le sens où roulait la voiture (avec un peu de hasard)
  # et ne bloque plus le passage.
  def knock_down(item, car)
    item.fallen = Gosu.angle(0, 0, car.vx, car.vy) + @rng.rand(-25.0..25.0)
    item.fall_t = 0.0
    @obstacles.each_value { |list| list.reject! { |ob| ob[3].equal?(item) } }
    @broken << [item.x, item.y]
    @fallen_list << item
  end

  # ---------------------------------------------------------- placement

  def add(item, *circles)
    @items << item
    t = Config::TILE
    circles = [[item.x, item.y, circles.first]] if circles.size == 1 && circles.first.is_a?(Numeric)
    circles.each do |ox, oy, r|
      ob = [ox, oy, r, item]
      (((oy - r) / t).floor..((oy + r) / t).floor).each do |ty|
        (((ox - r) / t).floor..((ox + r) / t).floor).each { |tx| @obstacles[[tx, ty]] << ob }
      end
    end
  end

  # street : direction de la rue (:h ou :v) pour un arbre du trottoir, nil au parc
  def new_tree(x, y, scale, street = nil)
    Tree.new(x, y, scale, @tree_sprites.sample(random: @rng), street && @tree_pits[street])
  end

  def add_bench(x, y, dx, dy)
    ax = dx.zero? ? 4 : 0
    ay = dy.zero? ? 4 : 0
    add(Bench.new(x, y, dx, dy), [x - ax, y - ay, 4.0], [x + ax, y + ay, 4.0])
  end

  # Pas de mobilier de trottoir sur la chaussée ni dans le couloir de la
  # diagonale (qui a le sien).
  def free_spot?(x, y)
    %i[sidewalk plaza].include?(@city.kind_at(x, y)) && @city.diag_dist(x, y) > @city.diag_corridor + 4
  end

  def add_street(item, *circles)
    add(item, *circles) if free_spot?(item.x, item.y)
  end

  # Le long de chaque côté de pâté. Positions repérées par i (case le long
  # du côté) et par la distance à la bordure : lampadaires toutes les 6
  # cases (3, 9, 15...), arbres entre deux, un banc, parfois une cabine.
  def place_street_furniture
    t = Config::TILE
    @city.each_block do |b|
      bx = b.tx
      by = b.ty
      sides = [
        # [bordure (x, y) en fonction de i, direction de la route, longueur]
        [->(i) { [(bx + i) * t + 8, by * t] }, 0, -1, b.tw],
        [->(i) { [(bx + i) * t + 8, (by + b.th) * t] }, 0, 1, b.tw],
        [->(i) { [bx * t, (by + i) * t + 8] }, -1, 0, b.th],
        [->(i) { [(bx + b.tw) * t, (by + i) * t + 8] }, 1, 0, b.th]
      ]
      sides.each do |curb, dx, dy, len|
        at = lambda do |i, dist|
          x, y = curb.(i)
          [(x - dx * dist).to_f, (y - dy * dist).to_f]
        end
        (3...len - 2).step(6) { |i| add_street(Lamp.new(*at.(i, CURB_LAMP), dx, dy), POLE_R) }
        (6...len - 2).step(6) do |i|
          add_street(new_tree(*at.(i, CURB_TREE), @rng.rand(0.85..1.1), dx.zero? ? :h : :v), TRUNK_R) if @rng.rand < 0.7
        end
        if @rng.rand < 0.35
          x, y = at.(len - 5, CURB_BENCH)
          ax = dx.zero? ? 4 : 0
          ay = dy.zero? ? 4 : 0
          add_street(Bench.new(x, y, dx, dy), [x - ax, y - ay, 4.0], [x + ax, y + ay, 4.0])
        end
        # limitation de vitesse, tournée vers les voitures de la voie la plus proche
        add_street(Sign.new(*at.(7, CURB_LAMP), dy, -dx, :limit50), POLE_R) if @rng.rand < 0.12
        add_street(Booth.new(*at.(5, CURB_BOOTH), dx, dy), 6.0) if @rng.rand < 0.1
      end
    end
  end

  # Les quais : lampadaires côté route, arbres, bancs tournés vers l'eau ;
  # lampadaires sur les ponts.
  def place_quays
    t = Config::TILE
    y0 = @city.river_y0
    h = @city.river_h
    q = City::QUAY
    banks = [
      # [y de la bordure, direction de la route, y du banc, regard du banc, y des arbres]
      [y0 * t, -1, (y0 + q) * t - 7, 1, y0 * t + 15],
      [(y0 + h) * t, 1, (y0 + h - q) * t + 7, -1, (y0 + h) * t - 15]
    ]
    @city.blocks_x.times do |bi|
      x0, = @city.block_origin(bi, City::RIVER_ROW)
      w = City::COL_BLOCKS[bi]
      banks.each do |curb, dy, bench_y, look, tree_y|
        (3...w - 2).step(6) { |i| add(Lamp.new((x0 + i) * t + 8.0, (curb - dy * CURB_LAMP).to_f, 0, dy), POLE_R) }
        (6...w - 2).step(6) do |i|
          add(new_tree((x0 + i) * t + 8.0, tree_y.to_f, @rng.rand(0.85..1.1), :h), TRUNK_R) if @rng.rand < 0.8
        end
        (4...w - 3).step(6) { |i| add_bench((x0 + i) * t + 8.0, bench_y.to_f, 0, look) if @rng.rand < 0.6 }
      end
    end
    City::BRIDGES.each do |kx|
      [3, 8, 12].each do |r|
        y = (y0 + r) * t + 8.0
        add(Lamp.new(@city.col_x(kx) * t - 5.0, y, 1, 0), POLE_R)
        add(Lamp.new((@city.col_x(kx) + @city.col_w(kx)) * t + 5.0, y, -1, 0), POLE_R)
      end
    end
  end

  # La diagonale : lampadaires des deux côtés (bras vers la chaussée) et
  # arbres en retrait, sur ses trottoirs.
  def place_diagonal
    @city.diagonal_segments.each do |a, c, b|
      len = Math.hypot(c[0] - a[0], c[1] - a[1])
      ux = (c[0] - a[0]) / len
      uy = (c[1] - a[1]) / len
      nx = -uy # perpendiculaire
      ny = ux
      inside = lambda do |x, y|
        t = Config::TILE
        x > b.tx * t + 4 && y > b.ty * t + 4 && x < (b.tx + b.tw) * t - 4 && y < (b.ty + b.th) * t - 4 &&
          %i[sidewalk plaza].include?(@city.kind_at(x, y))
      end
      (40...len).step(80) do |s|
        [1, -1].each do |side|
          d = @city.diag_half + 5
          x = a[0] + ux * s + nx * side * d
          y = a[1] + uy * s + ny * side * d
          add(Lamp.new(x, y, -nx * side, -ny * side), POLE_R) if inside.(x, y)
          d = @city.diag_half + 20
          x = a[0] + ux * (s + 40) + nx * side * d
          y = a[1] + uy * (s + 40) + ny * side * d
          add(new_tree(x, y, @rng.rand(0.9..1.1)), TRUNK_R) if inside.(x, y) && @rng.rand < 0.85
        end
      end
    end
  end

  # Arbres sur le terre-plein de l'avenue.
  def place_median
    t = Config::TILE
    y = (@city.row_y(City::AVENUE_ROW) + City::AVENUE_W / 2) * t
    (0...@city.width).step(3) do |tx|
      next unless [-1, 0, 1].all? { |d| @city.kind(tx + d, y / t) == :median }

      add(new_tree((tx + 0.5) * t, y.to_f, @rng.rand(0.8..1.0)), TRUNK_R)
    end
  end

  # Station-service : deux îlots de pompes sous un grand auvent, et le totem
  # des prix au coin de la cour, tourné vers la rue.
  def place_stations
    t = Config::TILE
    @city.stations.each do |st|
      # (auvent et pompes centrés dans la cour, qui fait au moins 192 x 128)
      x = st.tx * t + (st.tw * t - 192) / 2
      y = st.ty * t + (st.th * t - 128) / 2
      add(Canopy.new(x + 24.0, y + 16.0, x + 168.0, y + 112.0))
      [40, 88].each do |iy|
        island = Island.new(x + 62.0, y + iy - 3.0, x + 130.0, y + iy + 3.0)
        circles = (0..8).map { |k| [x + 66.0 + k * 7.5, y + iy.to_f, 3.5] }
        add(island, *circles)
        [76, 116].each { |ix| add(Pump.new(x + ix.to_f, y + iy.to_f)) }
        [72, 120].each { |ix| @glow_points << [x + ix.to_f, y + iy.to_f, CANOPY_Z[0] - 1, 80.0] }
      end
      tx = st.tx * t + 12.0 # totem au coin de la cour, côté rue
      ty = st.ty * t + 6.0
      add(Totem.new(tx, ty, 0, -1), [tx - 4, ty, 3.0], [tx + 4, ty, 3.0])
    end
  end

  # Parvis de l'hôpital : arbres et bancs en alternance.
  def place_plazas
    t = Config::TILE
    @city.each_block do |b|
      next unless b.kind == :hospital

      ix = (b.tx + City::SIDEWALK) * t
      iy = (b.ty + City::SIDEWALK) * t
      w = (b.tw - City::SIDEWALK * 2) * t
      (24...w - 8).step(48).each_with_index do |dx, k|
        add(new_tree(ix + dx.to_f, iy + 20.0, 1.0), TRUNK_R) if k.even?
        add_bench(ix + dx.to_f, iy + 44.0, 0, -1) if k.odd?
      end
    end
  end

  # Un feu à chaque branche d'un carrefour, pour la circulation qui arrive
  # (on roule à droite : le feu est au coin avant droit, ou à gauche si ce
  # coin est pris par la diagonale). Aux carrefours en T : STOP pour la rue
  # qui arrive, panneau "passage piétons" pour la route prioritaire.
  def place_traffic_lights
    t = Config::TILE
    (0..@city.blocks_x).each do |kx|
      (0..@city.blocks_y).each do |ky|
        arms = @city.arms(kx, ky)
        next if arms.size < 3

        x0 = @city.col_x(kx) * t
        x1 = x0 + @city.col_w(kx) * t
        y0 = @city.row_y(ky) * t
        y1 = y0 + @city.row_h(ky) * t
        offset = intersection_offset(kx, ky) # carrefours désynchronisés
        stop = stop_axis(kx, ky)
        phases = phases(kx, ky)
        used = [] # coins déjà occupés
        {
          # branche d'où arrivent les voitures => [coin à droite, coin à gauche]
          [0, 1]  => [[x1 + 5, y1 + 5], [x0 - 5, y1 + 5]],  # elles roulent vers le nord
          [0, -1] => [[x0 - 5, y0 - 5], [x1 + 5, y0 - 5]],  # vers le sud
          [-1, 0] => [[x0 - 5, y1 + 5], [x0 - 5, y0 - 5]],  # vers l'est
          [1, 0]  => [[x1 + 5, y0 - 5], [x1 + 5, y1 + 5]]   # vers l'ouest
        }.each do |(fx, fy), spots|
          next unless arms.include?([fx, fy])

          # le coin de gauche ne sert que si la diagonale a pris celui de droite,
          # et jamais s'il porte déjà un feu ou un panneau
          right_x, right_y = spots.first
          spots = spots.first(1) unless @city.diag_dist(right_x, right_y) <= @city.diag_corridor
          x, y = spots.find do |px, py|
            @city.kind_at(px, py) == :sidewalk && @city.diag_dist(px, py) > @city.diag_half + 6 &&
              used.none? { |ux, uy| (ux - px).abs < 4 && (uy - py).abs < 4 }
          end
          next unless x

          used << [x, y]

          axis = Scenery.axis_of(fx, fy)
          if stop
            add(Sign.new(x.to_f, y.to_f, fx, fy, axis == stop ? :stop : :crossing), POLE_R)
          else
            add(Light.new(x.to_f, y.to_f, fx, fy, axis, offset, phases), POLE_R)
          end
        end
        next if stop

        # branches de la diagonale : feu à droite, sur son trottoir
        cx, cy = @city.intersection_center(kx, ky)
        (arms - City::DIRS).each do |dx, dy|
          nx, ny = @city.intersection_center(kx + dx, ky + dy)
          len = Math.hypot(nx - cx, ny - cy)
          ux = (nx - cx) / len
          uy = (ny - cy) / len
          s = @city.entry_dist(kx, ky, dx, dy) + t + 4
          side = @city.diag_half + 9
          # les voitures arrivent dans le sens -u : leur droite est (uy, -ux)
          x = cx + ux * s + uy * side
          y = cy + uy * s - ux * side
          add(Light.new(x, y, ux, uy, :diag, offset, phases), POLE_R)
        end
      end
    end
  end

  # Parcs : des bancs puis des arbres, sans se marcher dessus ni toucher l'eau.
  def place_parks
    t = Config::TILE
    @city.each_block do |b|
      next unless %i[park big_park].include?(b.kind)

      ix = (b.tx + City::SIDEWALK) * t
      iy = (b.ty + City::SIDEWALK) * t
      w = (b.tw - City::SIDEWALK * 2) * t
      h = (b.th - City::SIDEWALK * 2) * t
      grass = lambda do |x, y|
        [[-14, -14], [14, -14], [-14, 14], [14, 14]].all? { |ox, oy| @city.kind_at(x + ox, y + oy) == :park }
      end
      placed = []
      benches = b.kind == :big_park ? 6 : 2
      trees = (w * h / 2600).clamp(8, 40)
      (benches * 20).times do
        break if placed.size >= benches

        dx, dy = [[0, 1], [0, -1], [1, 0], [-1, 0]].sample(random: @rng)
        x = ix + 20 + @rng.rand * (w - 40)
        y = iy + 20 + @rng.rand * (h - 40)
        next unless grass.(x, y)

        placed << [x, y]
        add_bench(x, y, dx, dy)
      end
      (trees * 6).times do
        break if placed.size >= benches + trees

        x = ix + 12 + @rng.rand * (w - 24)
        y = iy + 12 + @rng.rand * (h - 24)
        next if placed.any? { |px, py| Math.hypot(px - x, py - y) < 30 } || !grass.(x, y)

        placed << [x, y]
        add(new_tree(x, y, @rng.rand(0.9..1.35)), TRUNK_R)
      end
    end
  end
end
