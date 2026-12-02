require_relative "textures"
require_relative "walker"

# Les piétons : ils font le tour des pâtés de maisons par le trottoir et
# traversent aux passages piétons quand le feu est rouge pour les voitures.
#
# Réseau de marche : chaque pâté a 4 "coins" (0 = nord-ouest, 1 = nord-est,
# 2 = sud-est, 3 = sud-ouest), au milieu du trottoir. On va d'un coin au
# suivant (sens horaire ou non), ou on traverse vers le coin du pâté voisin.
class Pedestrian
  include Walker

  WALK_SPEED = (26.0..38.0)
  RUN_SPEED  = 80.0
  TURN_SPEED = 540.0
  STEP_LEN   = 8.0
  STUCK_TIME = 2.5 # sans se rapprocher de son but : on fait demi-tour

  attr_reader :x, :y, :state, :angle, :inset
  attr_reader :sheet # planche du personnage debout
  # trajet : pâté (bi, bj), coin visé, sens du tour (1 / -1), points de passage
  attr_accessor :bi, :bj, :corner, :dir, :path

  # inset : "couloir" personnel sur le trottoir (distance au bord du pâté)
  def initialize(x, y, down_image, rng, inset, sheet)
    @sheet = sheet
    @x = x.to_f
    @y = y.to_f
    @down_image = down_image
    @rng = rng
    @angle = rng.rand(360.0)
    @speed = rng.rand(WALK_SPEED)
    @inset = inset
    @reflex = rng.rand < 0.6 # certains ne voient pas la voiture arriver
    @state = :walk # :walk, :wait, :flee, :down
    @path = []     # waypoints : [x, y, feu à attendre ou nil]
    @walk_dist = 0.0
    @vx = @vy = 0.0
    @flee_time = 0.0
    @down_time = 0.0
    @moving = false
  end

  def down? = @state == :down
  def moving? = @moving
  def reflex? = @reflex
  def gone? = down? && @down_time > Crowd::BODY_TIME

  # Corps au sol : [image, opacité 0..1] (il s'efface à la fin).
  def sprite
    fade = @down_time > Crowd::BODY_TIME - 2 ? ((Crowd::BODY_TIME - @down_time) / 2).clamp(0.0, 1.0) : 1.0
    [@down_image, fade]
  end

  def update(dt, crowd, map)
    case @state
    when :down then update_down(dt, map)
    when :flee then update_flee(dt, map)
    when :wait
      @moving = false
      wp = @path.first
      @state = :walk if wp.nil? || crowd.can_cross?(wp[2])
    else
      update_walk(dt, crowd)
    end
  end

  # Une voiture fonce dessus : on court sur le côté.
  def flee(dx, dy)
    return if down?

    @state = :flee
    @flee_dx = dx
    @flee_dy = dy
    @flee_time = 0.9
  end

  # Renversé par une voiture.
  def knock_down(vx, vy)
    @state = :down
    @vx = vx
    @vy = vy
    @spin = @rng.rand(-500.0..500.0)
    @down_time = 0.0
  end

  def push(dx, dy, map)
    nx = @x + dx
    ny = @y + dy
    return if map.solid_at?(nx, ny)

    @x = nx
    @y = ny
  end

  # Nouveau but : on repart de zéro pour juger si l'on progresse.
  def reset_progress
    @stuck = 0.0
    @best_dist = nil
  end

  private

  def update_walk(dt, crowd)
    crowd.plan(self) if @path.empty?
    wp = @path.first
    return unless wp

    tx, ty, = wp
    dx = tx - @x
    dy = ty - @y
    dist = Math.hypot(dx, dy)
    step = @speed * dt
    if dist <= step
      @x = tx
      @y = ty
      @path.shift
      reset_progress
      # Au bord du trottoir : on attend que les voitures aient le rouge.
      nxt = @path.first
      @state = :wait if nxt && nxt[2] && !crowd.can_cross?(nxt[2])
    else
      nx = @x + dx / dist * step
      ny = @y + dy / dist * step
      # Une voiture (garée, accidentée...) barre le chemin : on ne lui
      # rentre pas dedans, on la contourne (pas de côté, du côté du but).
      # (si l'on est déjà coincé contre une carrosserie, on peut se dégager)
      if !crowd.car_at?(nx, ny) || crowd.car_at?(@x, @y)
        @x = nx
        @y = ny
      elsif (side = sidestep(dx / dist, dy / dist, step, crowd))
        @x, @y = side
      end
    end
    @moving = true
    @walk_dist += step
    turn_towards(Gosu.angle(0, 0, dx, dy), dt) if dist > 0.5
    check_progress(dt, dist, crowd)
  end

  # Contourne une voiture : on essaie de partir en biais, puis de côté
  # (toujours du même côté tant qu'on longe la même voiture).
  def sidestep(ux, uy, step, crowd)
    @side ||= @rng.rand < 0.5 ? 1 : -1
    [45, 90].each do |deg|
      [@side, -@side].each do |s|
        a = deg * s * Math::PI / 180
        vx = ux * Math.cos(a) - uy * Math.sin(a)
        vy = ux * Math.sin(a) + uy * Math.cos(a)
        nx = @x + vx * step
        ny = @y + vy * step
        next if crowd.car_at?(nx, ny)

        @side = s
        return [nx, ny]
      end
    end
    nil
  end

  # On n'avance plus vers son but (bloqué, bousculé) : au bout d'un moment,
  # on renonce et on fait demi-tour.
  def check_progress(dt, dist, crowd)
    @stuck ||= 0.0
    @best_dist ||= dist
    if dist < @best_dist - 1.5 # a vraiment progressé
      @best_dist = dist
      @stuck = 0.0
    else
      @stuck += dt
    end
    return if @stuck < STUCK_TIME

    @stuck = 0.0
    @best_dist = nil
    crowd.unstick(self)
  end

  def update_flee(dt, map)
    @flee_time -= dt
    nx = @x + @flee_dx * RUN_SPEED * dt
    ny = @y + @flee_dy * RUN_SPEED * dt
    @x = nx unless map.solid_at?(nx, @y)
    @y = ny unless map.solid_at?(@x, ny)
    @moving = true
    @walk_dist += RUN_SPEED * dt
    turn_towards(Gosu.angle(0, 0, @flee_dx, @flee_dy), dt)
    @state = :walk if @flee_time <= 0 # reprend son chemin (waypoint courant)
  end

  def update_down(dt, map)
    @down_time += dt
    speed = Math.hypot(@vx, @vy)
    return if speed < 1 && @spin.abs < 1

    nx = @x + @vx * dt
    ny = @y + @vy * dt
    if map.solid_at?(nx, ny)
      @vx *= -0.3
      @vy *= -0.3
    else
      @x = nx
      @y = ny
    end
    slow = [speed - 260 * dt, 0].max / [speed, 0.001].max # frottement au sol
    @vx *= slow
    @vy *= slow
    @angle = (@angle + @spin * dt) % 360
    @spin *= Math.exp(-4 * dt)
  end
end

# Gère la population de piétons autour du joueur.
class Crowd
  MAX_PEDS     = 70
  SPAWN_MAX    = 600  # rayon autour du joueur où vivent les piétons
  DESPAWN      = 800
  OFFSCREEN    = 24   # marge hors de l'écran pour l'apparition
  BODY_TIME    = 12.0 # secondes au sol avant de disparaître
  HIT_SPEED    = 45.0 # vitesse de voiture qui renverse
  CROSSWALK    = 9    # distance entre le coin du pâté et le milieu du passage piéton
  CURB         = 4    # on s'arrête à 4 px du bord du trottoir
  PERSONAL_SPACE = 10 # distance minimale entre deux piétons

  # Coin -> coin miroir chez le voisin de gauche/droite et du dessus/dessous.
  MIRROR_X = [1, 0, 3, 2].freeze
  MIRROR_Y = [3, 2, 1, 0].freeze

  def self.shadow = @shadow ||= Textures.shadow

  attr_reader :peds, :knocked, :hits # hits : [[x, y, vitesse]] renversés à cette image (son)

  def initialize(city, scenery, seed: 4321)
    @city = city
    @scenery = scenery
    @rng = Random.new(seed)
    @looks = Array.new(14) do
      look = Textures.random_look(@rng)
      [Textures.character_down(look), Textures.person_sheet(look)]
    end
    @peds = []
    @hits = []
    @knocked = 0
    @first = true # au démarrage, on remplit aussi l'écran
  end

  # Toutes les images des piétons (pour l'atlas OpenGL).
  def images = @looks.flat_map { |down, sheet| [down] + sheet.values } + [Crowd.shadow]

  def update(dt, player, cars, map, on_foot, camera)
    @hits.clear
    @cars = cars
    @camera = camera
    populate(player, camera)
    @peds.dup.each { |p| p.update(dt, self, map) } # (copie : unstick peut en retirer)
    react_to_cars(cars, map)
    push_by_player(player, map) if on_foot
    separate(map)
    @peds.reject! { |p| p.gone? || Gosu.distance(p.x, p.y, player.x, player.y) > DESPAWN }
  end

  # Une voiture occupe-t-elle ce point ? (avec une petite marge)
  def car_at?(x, y)
    @cars&.any? { |c| (c.x - x).abs < 30 && (c.y - y).abs < 30 && c.contains?(x, y, 3) }
  end

  # Piéton bloqué : hors de l'écran, il disparaît (un autre apparaîtra
  # ailleurs) ; sinon il fait demi-tour vers le coin le plus proche.
  def unstick(p)
    if @camera && !@camera.sees?(p.x, p.y, 20)
      @peds.delete(p)
      return
    end
    # On repart vers le coin d'où l'on venait (pas vers celui qui est bloqué).
    p.corner = (p.corner - p.dir) % 4
    p.dir = -p.dir
    p.path.clear
    p.path << [*corner_pos(p.bi, p.bj, p.corner, p.inset), nil]
    p.reset_progress
  end

  # Peut-on traverser ? (feu rouge pour les voitures de l'axe traversé)
  def can_cross?(light)
    return true unless light

    kx, ky, axis = light
    return true unless @scenery.lights_at?(kx, ky) # STOP : les voitures s'arrêtent

    @scenery.intersection_state(kx, ky, axis) == :red
  end

  # Choisit la suite du trajet d'un piéton arrivé à un coin.
  def plan(p)
    r = @rng.rand
    return if r < 0.25 && cross(p)

    p.dir = -p.dir if r > 0.85 # demi-tour
    p.corner = (p.corner + p.dir) % 4
    p.path << [*corner_pos(p.bi, p.bj, p.corner, p.inset), nil]
  end

  private

  # Rectangle d'un pâté (trottoir compris), en pixels monde.
  def block_rect(bi, bj)
    t = Config::TILE
    b = @city.block(bi, bj)
    [b.tx * t, b.ty * t, (b.tx + b.tw) * t, (b.ty + b.th) * t]
  end

  # sx, sy : côté du coin (-1 = ouest/nord, +1 = est/sud)
  def corner_sides(c) = [[1, 2].include?(c) ? 1 : -1, [2, 3].include?(c) ? 1 : -1]

  # Coordonnées monde d'un coin de pâté, à "inset" du bord.
  def corner_pos(bi, bj, c, inset)
    x0, y0, x1, y1 = block_rect(bi, bj)
    sx, sy = corner_sides(c)
    cx = sx.positive? ? x1 : x0
    cy = sy.positive? ? y1 : y0
    [cx - sx * inset, cy - sy * inset]
  end

  # Traversée vers le pâté voisin, horizontalement ou verticalement.
  def cross(p)
    sx, sy = corner_sides(p.corner)
    b = @city.block(p.bi, p.bj) # (un pâté réuni couvre plusieurs colonnes)
    # carrefour concerné (indices dans la grille des carrefours)
    kx = sx.positive? ? b.bi1 + 1 : b.bi0
    ky = sy.positive? ? b.bj1 + 1 : b.bj0
    side_x = @city.block(sx.positive? ? b.bi1 + 1 : b.bi0 - 1, p.bj)
    side_y = @city.block(p.bi, sy.positive? ? b.bj1 + 1 : b.bj0 - 1)
    options = []
    options << :x if side_x&.walkable? # (pas vers la rivière, ni les pâtés de la diagonale)
    options << :y if side_y&.walkable?
    return false if options.empty?

    x0, y0, x1, y1 = block_rect(p.bi, p.bj)
    cx = sx.positive? ? x1 : x0
    cy = sy.positive? ? y1 : y0
    lane = (p.inset - 16) * 1.2 # décalage personnel sur le passage (±5 px)

    t = Config::TILE
    if options.sample(random: @rng) == :x
      road = @city.col_w(kx) * t
      y = cy - sy * (CROSSWALK + lane)
      p.path << [cx - sx * CURB, y, nil]
      p.path << [cx + sx * (road + CURB), y, [kx, ky, :ns]] # on coupe une route verticale
      p.bi = side_x.bi0
      p.bj = side_x.bj0
      p.corner = MIRROR_X[p.corner]
    else
      road = @city.row_h(ky) * t
      x = cx - sx * (CROSSWALK + lane)
      p.path << [x, cy - sy * CURB, nil]
      p.path << [x, cy + sy * (road + CURB), [kx, ky, :ew]] # on coupe une route horizontale
      p.bi = side_y.bi0
      p.bj = side_y.bj0
      p.corner = MIRROR_Y[p.corner]
    end
    p.path << [*corner_pos(p.bi, p.bj, p.corner, p.inset), nil]
    true
  end

  # Fait apparaître des piétons sur les trottoirs autour du joueur.
  # Hors de l'écran (sauf au démarrage, où l'on remplit aussi l'écran).
  def populate(player, camera)
    tries = 0
    max_tries = @first ? 3000 : 12
    while @peds.size < MAX_PEDS && tries < max_tries
      tries += 1
      bi = @rng.rand(@city.blocks_x)
      bj = @rng.rand(@city.blocks_y)
      next unless @city.block(bi, bj)&.walkable?
      c = @rng.rand(4)
      dir = @rng.rand < 0.5 ? 1 : -1
      inset = 16 + @rng.rand(-4.0..4.0)
      ax, ay = corner_pos(bi, bj, c, inset)
      bx, by = corner_pos(bi, bj, (c + dir) % 4, inset)
      f = @rng.rand
      x = ax + (bx - ax) * f
      y = ay + (by - ay) * f
      next if Gosu.distance(x, y, player.x, player.y) > SPAWN_MAX
      next if Gosu.distance(x, y, player.x, player.y) < 40
      next if !@first && camera.sees?(x, y, OFFSCREEN)

      down, sheet = @looks.sample(random: @rng)
      p = Pedestrian.new(x, y, down, @rng, inset, sheet)
      p.bi = bi
      p.bj = bj
      p.dir = dir
      p.corner = (c + dir) % 4
      p.path << [bx, by, nil]
      @peds << p
    end
    @first = false
  end

  def react_to_cars(cars, map)
    cars.each do |car|
      v = Math.hypot(car.vx, car.vy)
      @peds.each do |p|
        next if p.down?

        if car.contains?(p.x, p.y, 3)
          if v > HIT_SPEED
            p.knock_down(car.vx * 0.8 + @rng.rand(-20.0..20.0), car.vy * 0.8 + @rng.rand(-20.0..20.0))
            car.vx *= 0.93
            car.vy *= 0.93
            @knocked += 1
            @hits << [p.x, p.y, v]
          else
            # voiture lente : le piéton est poussé sur le côté
            dx = p.x - car.x
            dy = p.y - car.y
            len = [Math.hypot(dx, dy), 0.001].max
            p.push(dx / len * 2, dy / len * 2, map)
          end
          next
        end

        next if v < 50 || !p.reflex?

        # La voiture arrive droit sur lui ?
        ux = car.vx / v
        uy = car.vy / v
        rx = p.x - car.x
        ry = p.y - car.y
        along = rx * ux + ry * uy
        side = rx * -uy + ry * ux
        next unless along.positive? && along < 25 + v * 0.25 && side.abs < 20

        s = side.zero? ? (@rng.rand < 0.5 ? 1 : -1) : (side <=> 0)
        p.flee(-uy * s, ux * s)
      end
    end
  end

  # Les piétons se repoussent doucement pour ne pas se chevaucher.
  # Grille de 16 px : on ne compare que les voisins proches.
  def separate(map)
    t = Config::TILE
    grid = Hash.new { |h, k| h[k] = [] }
    standing = @peds.reject(&:down?)
    standing.each { |p| grid[[(p.x / t).floor, (p.y / t).floor]] << p }
    standing.each do |p|
      gx = (p.x / t).floor
      gy = (p.y / t).floor
      (gx - 1..gx + 1).each do |cx|
        (gy - 1..gy + 1).each do |cy|
          grid.fetch([cx, cy], nil)&.each do |o|
            next if o.equal?(p) || o.object_id < p.object_id # chaque paire une seule fois

            dx = o.x - p.x
            dy = o.y - p.y
            d = Math.hypot(dx, dy)
            next if d >= PERSONAL_SPACE

            if d < 0.01 # exactement superposés : direction au hasard
              a = @rng.rand * Math::PI * 2
              dx = Math.cos(a)
              dy = Math.sin(a)
              d = 1.0
            end
            push = (PERSONAL_SPACE - d) / 2 * 0.5 # moitié chacun, en douceur
            p.push(-dx / d * push, -dy / d * push, map)
            o.push(dx / d * push, dy / d * push, map)
          end
        end
      end
    end
  end

  def push_by_player(player, map)
    @peds.each do |p|
      next if p.down?

      dx = p.x - player.x
      dy = p.y - player.y
      d = Math.hypot(dx, dy)
      next if d > 8 || d < 0.001

      p.push(dx / d * (8 - d), dy / d * (8 - d), map)
    end
  end
end
