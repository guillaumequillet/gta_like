require_relative "textures"

# Mobilier urbain : lampadaires, arbres, bancs, cabines téléphoniques et feux
# tricolores (placement, collisions, cycle des feux, poteaux arrachés).
# Le dessin en 3D est fait par OpenGL (voir gl/world_mesh.rb et gl/gl_world.rb).
class Scenery
  # low / high : textures de feuillage du gros cube et du petit cube du dessus
  Tree  = Struct.new(:x, :y, :scale, :low, :high)
  # fallen : angle de chute (degrés) une fois arraché, nil s'il est debout
  # fall_t : secondes écoulées depuis l'arrachage (animation de la chute)
  Lamp  = Struct.new(:x, :y, :dx, :dy, :fallen, :fall_t) # (dx, dy) : direction de la route
  Bench = Struct.new(:x, :y, :dx, :dy)      # (dx, dy) : direction où l'on regarde
  Booth = Struct.new(:x, :y)
  # face : direction vers laquelle les feux sont tournés ; axis : :ns ou :ew
  Light = Struct.new(:x, :y, :fx, :fy, :axis, :offset, :fallen, :fall_t)

  FALL_TIME = 0.6 # durée de la chute d'un poteau arraché (secondes)

  BREAK_SPEED = 55.0 # vitesse (px/s) à partir de laquelle une voiture arrache un poteau
  BREAK_SLOW  = 0.85 # vitesse conservée par la voiture

  TRUNK_H  = 9.0  # hauteur du tronc (début du feuillage)
  POLE_H   = 30.0 # hauteur des lampadaires
  ARM_LEN  = 7.0
  TRUNK_R  = 3.0  # rayons de collision
  POLE_R   = 2.0

  # Distance à la bordure du trottoir (le trottoir fait 32 px de large).
  CURB_LAMP  = 5
  CURB_TREE  = 9
  CURB_BENCH = 25 # en retrait, contre les façades
  CURB_BOOTH = 24

  # Feux : cycle commun, décalé d'un carrefour à l'autre.
  #   0 - 6 s : vert nord-sud | 6 - 7,5 : orange | 7,5 - 8,5 : tout rouge
  #   puis la même chose pour l'axe est-ouest.
  LIGHT_CYCLE = 17.0
  LIGHT_POLE_H = 18.0
  LIGHT_HEAD = [18.0, 28.0] # hauteur bas / haut du boîtier



  attr_reader :fallen_list # tous les poteaux arrachés depuis le début (pour OpenGL)
  attr_reader :items, :broken # broken : [[x, y]] poteaux arrachés à cette image (son)

  def initialize(city, seed: 1234)
    @city = city
    @rng = Random.new(seed + 555)
    @time = 0.0
    @leaves = Array.new(3) { |i| Textures.leaves(seed + i) }
    @bark = Textures.bark(seed)
    @tree_shadow = Textures.blob_shadow(24, 16)
    @small_shadow = Textures.blob_shadow(16, 12)
    @lamp_head = Textures.lamp_head
    @bench_seat = { true => Textures.bench_seat(true), false => Textures.bench_seat(false) }
    @booth_side = Textures.booth_side
    @booth_top  = Textures.booth_top
    @light_faces = %i[red yellow green].to_h { |s| [s, Textures.light_face(s)] }
    @light_tops = {}
    @items = []
    @obstacles = Hash.new { |h, k| h[k] = [] } # case -> [[x, y, rayon, objet], ...]
    @broken = []
    @fallen_list = []
    place_street_furniture
    place_traffic_lights
    place_parks
  end

  # Images du mobilier (pour le rendu OpenGL).
  def art
    { tree_shadow: @tree_shadow, small_shadow: @small_shadow, lamp_head: @lamp_head, bark: @bark,
      bench_seat: @bench_seat, booth_side: @booth_side, booth_top: @booth_top,
      light_faces: @light_faces }
  end

  # Dessus d'un feu, avec la couleur allumée du côté de la face.
  def light_top(side, state)
    @light_tops[[side, state]] ||= Textures.light_top(side, state)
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
  # Servira aussi au trafic.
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
        next unless item.is_a?(Lamp) || item.is_a?(Light)
        next if item.fallen
        next unless car.contains?(ox, oy, r + reach) # touché à la prochaine image

        knock_down(item, car)
        car.vx *= BREAK_SLOW
        car.vy *= BREAK_SLOW
      end
    end
  end

  private

  # ------------------------------------------------------------- dessin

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

  def new_tree(x, y, scale)
    Tree.new(x, y, scale, @leaves.sample(random: @rng), @leaves.sample(random: @rng))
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
    each_block do |bx, by|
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
          add(new_tree(*at.(i, CURB_TREE), @rng.rand(0.85..1.1)), TRUNK_R) if @rng.rand < 0.7
        end
        add_bench(*at.(11, CURB_BENCH), dx, dy) if @rng.rand < 0.35
        add(Booth.new(*at.(5, CURB_BOOTH)), 6.0) if @rng.rand < 0.1
      end
    end
  end

  # Un feu à chaque coin de carrefour, pour la circulation qui arrive
  # (on roule à droite : le feu est au coin avant droit).
  def place_traffic_lights
    t = Config::TILE
    p = City::PERIOD
    r = City::ROAD
    (0..(@city.width - r) / p).each do |kx|
      (0..(@city.height - r) / p).each do |ky|
        ix = kx * p
        iy = ky * p
        offset = intersection_offset(kx, ky) # carrefours désynchronisés
        [
          # coin (case trottoir), position du poteau, face, axe
          [[ix + r, iy + r], [(ix + r) * t + 5, (iy + r) * t + 5], [0, 1], :ns],   # vers le nord
          [[ix - 1, iy - 1], [ix * t - 5, iy * t - 5], [0, -1], :ns],             # vers le sud
          [[ix - 1, iy + r], [ix * t - 5, (iy + r) * t + 5], [-1, 0], :ew],       # vers l'est
          [[ix + r, iy - 1], [(ix + r) * t + 5, iy * t - 5], [1, 0], :ew]         # vers l'ouest
        ].each do |(tx, ty), (x, y), (fx, fy), axis|
          next unless @city.kind(tx, ty) == :sidewalk

          add(Light.new(x.to_f, y.to_f, fx, fy, axis, offset), POLE_R)
        end
      end
    end
  end

  # Parcs : deux bancs puis des arbres, sans se marcher dessus.
  def place_parks
    t = Config::TILE
    each_block do |bx, by|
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

  def each_block
    p = City::PERIOD
    bxs = (@city.width - City::ROAD) / p
    bys = (@city.height - City::ROAD) / p
    bys.times { |j| bxs.times { |i| yield i * p + City::ROAD, j * p + City::ROAD } }
  end
end
