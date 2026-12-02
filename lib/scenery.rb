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
  # face : direction vers laquelle les feux sont tournés ; axis : :ns ou :ew
  Light = Struct.new(:x, :y, :fx, :fy, :axis, :offset, :fallen, :fall_t)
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

  # Feux aux carrefours à quatre branches. Aux carrefours en T (tour de la
  # ville, quais), un STOP pour la rue qui arrive (l'autre axe a la
  # priorité) ; rien dans les virages (deux branches).
  def lights_at?(kx, ky) = @city.arms(kx, ky).size == 4

  # Axe (:ns ou :ew) qui doit marquer l'arrêt au STOP, ou nil.
  def stop_axis(kx, ky)
    arms = @city.arms(kx, ky)
    return nil unless arms.size == 3

    missing = City::DIRS - arms
    missing.first[0].zero? ? :ns : :ew
  end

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

  # État d'un feu : :green, :yellow ou :red, pour un axe (:ns ou :ew).
  def light_state(axis, offset = 0.0)
    t = (@time + offset) % LIGHT_CYCLE
    t -= LIGHT_CYCLE / 2 if axis == :ew # l'axe est-ouest est décalé d'un demi-cycle
    t %= LIGHT_CYCLE
    return :green if t < 6.0
    return :yellow if t < 7.5

    :red
  end

  # État du feu d'un carrefour (kx, ky = indices du carrefour dans la grille).
  def intersection_state(kx, ky, axis) = light_state(axis, intersection_offset(kx, ky))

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

  # Le long de chaque côté de bloc. Positions repérées par i (case le long
  # du côté) et par la distance à la bordure.
  #   i = 3, 9 : lampadaires   i = 6, 12 : arbres   i = 11 : banc   i = 5 : cabine
  def place_street_furniture
    t = Config::TILE
    blk = City::BLOCK
    @city.each_block do |bx, by|
      sides = [
        # [bordure (x, y) en fonction de i, direction de la route]
        [->(i) { [(bx + i) * t + 8, by * t] }, 0, -1],
        [->(i) { [(bx + i) * t + 8, (by + blk) * t] }, 0, 1],
        [->(i) { [bx * t, (by + i) * t + 8] }, -1, 0],
        [->(i) { [(bx + blk) * t, (by + i) * t + 8] }, 1, 0]
      ]
      sides.each do |curb, dx, dy|
        at = lambda do |i, dist|
          x, y = curb.(i)
          [(x - dx * dist).to_f, (y - dy * dist).to_f]
        end
        [3, 9].each { |i| add(Lamp.new(*at.(i, CURB_LAMP), dx, dy), POLE_R) }
        [6, 12].each do |i|
          add(new_tree(*at.(i, CURB_TREE), @rng.rand(0.85..1.1), dx.zero? ? :h : :v), TRUNK_R) if @rng.rand < 0.7
        end
        add_bench(*at.(11, CURB_BENCH), dx, dy) if @rng.rand < 0.35
        # limitation de vitesse, tournée vers les voitures de la voie la plus proche
        add(Sign.new(*at.(7, CURB_LAMP), dy, -dx, :limit50), POLE_R) if @rng.rand < 0.12
        add(Booth.new(*at.(5, CURB_BOOTH), dx, dy), 6.0) if @rng.rand < 0.1
      end
    end
  end

  # Les quais : lampadaires côté route, arbres, bancs tournés vers l'eau ;
  # lampadaires sur les ponts.
  def place_quays
    t = Config::TILE
    p = City::PERIOD
    y0 = @city.river_y0
    q = City::QUAY
    banks = [
      # [y de la bordure, direction de la route, y du banc, regard du banc, y des arbres]
      [y0 * t, -1, (y0 + q) * t - 7, 1, y0 * t + 15],
      [(y0 + City::BLOCK) * t, 1, (y0 + City::BLOCK - q) * t + 7, -1, (y0 + City::BLOCK) * t - 15]
    ]
    @city.blocks_x.times do |bi|
      x0 = bi * p + City::ROAD
      banks.each do |curb, dy, bench_y, look, tree_y|
        [3, 9].each { |i| add(Lamp.new((x0 + i) * t + 8.0, (curb - dy * CURB_LAMP).to_f, 0, dy), POLE_R) }
        [6, 12].each do |i|
          add(new_tree((x0 + i) * t + 8.0, tree_y.to_f, @rng.rand(0.85..1.1), :h), TRUNK_R) if @rng.rand < 0.8
        end
        [4, 10].each { |i| add_bench((x0 + i) * t + 8.0, bench_y.to_f, 0, look) if @rng.rand < 0.6 }
      end
    end
    City::BRIDGES.each do |kx|
      [3, 8, 12].each do |r|
        y = (y0 + r) * t + 8.0
        add(Lamp.new((kx * p) * t - 5.0, y, 1, 0), POLE_R)
        add(Lamp.new((kx * p + City::ROAD) * t + 5.0, y, -1, 0), POLE_R)
      end
    end
  end

  # Station-service : deux îlots de pompes sous un grand auvent, et le totem
  # des prix au coin de la cour, tourné vers la rue.
  def place_stations
    t = Config::TILE
    @city.stations.each do |st|
      x = st.tx * t
      y = st.ty * t
      add(Canopy.new(x + 24.0, y + 16.0, x + 168.0, y + 112.0))
      [40, 88].each do |iy|
        island = Island.new(x + 62.0, y + iy - 3.0, x + 130.0, y + iy + 3.0)
        circles = (0..8).map { |k| [x + 66.0 + k * 7.5, y + iy.to_f, 3.5] }
        add(island, *circles)
        [76, 116].each { |ix| add(Pump.new(x + ix.to_f, y + iy.to_f)) }
        [72, 120].each { |ix| @glow_points << [x + ix.to_f, y + iy.to_f, CANOPY_Z[0] - 1, 80.0] }
      end
      add(Totem.new(x + 12.0, y + 6.0, 0, -1), [x + 8.0, y + 6.0, 3.0], [x + 16.0, y + 6.0, 3.0])
    end
  end

  # Parvis de l'hôpital : arbres en bacs et bancs.
  def place_plazas
    t = Config::TILE
    City::SPECIAL_BLOCKS.each do |(bi, bj), kind|
      next unless kind == :hospital

      bx, by = @city.block_origin(bi, bj)
      ix = (bx + City::SIDEWALK) * t
      iy = (by + City::SIDEWALK) * t
      [24, 72, 120, 168].each_with_index do |dx, k|
        add(new_tree(ix + dx.to_f, iy + 20.0, 1.0), TRUNK_R) if k.even?
        add_bench(ix + dx.to_f, iy + 44.0, 0, -1) if k.odd?
      end
    end
  end

  # Un feu à chaque coin de carrefour, pour la circulation qui arrive
  # (on roule à droite : le feu est au coin avant droit). Sur la route du
  # tour de ville : STOP pour la rue qui arrive, panneau "passage piétons"
  # pour la route prioritaire, rien aux quatre coins de la ville.
  def place_traffic_lights
    t = Config::TILE
    p = City::PERIOD
    r = City::ROAD
    (0..@city.blocks_x).each do |kx|
      (0..@city.blocks_y).each do |ky|
        ix = kx * p
        iy = ky * p
        next if @city.arms(kx, ky).size < 3

        offset = intersection_offset(kx, ky) # carrefours désynchronisés
        stop = stop_axis(kx, ky)
        [
          # coin (case trottoir), position du poteau, face, axe
          [[ix + r, iy + r], [(ix + r) * t + 5, (iy + r) * t + 5], [0, 1], :ns],   # vers le nord
          [[ix - 1, iy - 1], [ix * t - 5, iy * t - 5], [0, -1], :ns],             # vers le sud
          [[ix - 1, iy + r], [ix * t - 5, (iy + r) * t + 5], [-1, 0], :ew],       # vers l'est
          [[ix + r, iy - 1], [(ix + r) * t + 5, iy * t - 5], [1, 0], :ew]         # vers l'ouest
        ].each do |(tx, ty), (x, y), (fx, fy), axis|
          next unless @city.kind(tx, ty) == :sidewalk
          next unless @city.link?(kx, ky, fx, fy) # la rue d'où arrivent ces voitures

          if stop
            add(Sign.new(x.to_f, y.to_f, fx, fy, axis == stop ? :stop : :crossing), POLE_R)
          else
            add(Light.new(x.to_f, y.to_f, fx, fy, axis, offset), POLE_R)
          end
        end
      end
    end
  end

  # Parcs : deux bancs puis des arbres, sans se marcher dessus.
  def place_parks
    t = Config::TILE
    @city.each_block do |bx, by|
      ix = bx + City::SIDEWALK
      iy = by + City::SIDEWALK
      next unless @city.kind(ix, iy) == :park

      area = City::INNER * t
      placed = []
      2.times do
        dx, dy = [[0, 1], [0, -1], [1, 0], [-1, 0]].sample(random: @rng)
        x = ix * t + 20 + @rng.rand * (area - 40)
        y = iy * t + 20 + @rng.rand * (area - 40)
        placed << [x, y]
        add_bench(x, y, dx, dy)
      end
      40.times do
        break if placed.size >= 11

        x = ix * t + 12 + @rng.rand * (area - 24)
        y = iy * t + 12 + @rng.rand * (area - 24)
        next if placed.any? { |px, py| Math.hypot(px - x, py - y) < 30 }

        placed << [x, y]
        add(new_tree(x, y, @rng.rand(0.9..1.35)), TRUNK_R)
      end
    end
  end
end
