require_relative "car"

# Circulation automatique.
#
# Les routes forment une grille de carrefours (kx, ky). Une voiture roule sur
# la voie de droite vers le carrefour suivant, où elle va tout droit, tourne
# à gauche ou à droite (choisi à l'avance, pour ralentir à temps).
#
# Conduite : la voiture utilise la même physique que celle du joueur ;
# le "chauffeur" règle juste gaz / frein / volant pour suivre des points de
# passage, à une vitesse cible = la plus petite de plusieurs contraintes
# (croisière, virage, feu, voiture ou piéton devant, priorité à gauche).
class Traffic
  T        = Config::TILE
  HALF     = City::ROAD * T / 2 # demi-largeur d'une route
  LANE     = HALF / 2           # décalage du milieu de la voie de droite
  SPACING  = City::PERIOD * T   # distance entre deux carrefours

  CRUISE       = 100.0 # px/s (~60 km/h)
  RIGHT_TURN_V = 32.0
  LEFT_TURN_V  = 45.0
  DECEL        = 140.0 # freinage "confortable" pour calculer les vitesses cibles
  REACH        = 10.0  # distance pour valider un point de passage

  MAX_CARS = 16
  VAN_SHARE = 0.25 # proportion de camionnettes dans la circulation
  SPAWN_MAX = 650
  DESPAWN   = 1000

  DIRS = [[0, -1], [1, 0], [0, 1], [-1, 0]].freeze # nord, est, sud, ouest

  # Un chauffeur et son trajet.
  # detour : nombre de points de dépassement restant en tête du trajet (0 = aucun)
  # stop_wait / stop_done : arrêt marqué au STOP
  Driver = Struct.new(:car, :dir, :kx, :ky, :turn, :dir2, :entry, :stop, :path,
                      :committed, :lost_time, :blocked_time, :detour, :stuck_time, :honk_cd,
                      :stop_wait, :stop_done, :ped_wait)

  STOP_WAIT = 0.8 # secondes à l'arrêt au STOP avant de repartir
  PED_PATIENCE = 3.0 # arrêtée pour un piéton depuis ce temps : on repart au pas
  CREEP = 12.0       # vitesse "au pas" (le piéton est poussé sur le côté)

  PARKED_GAP  = 30   # distance supplémentaire derrière une voiture garée
  DETOUR_WAIT = 1.2  # secondes derrière une voiture immobile avant de la dépasser
  STUCK_LIMIT = 30.0 # au-delà, une voiture bloquée hors écran disparaît
  HONK_AFTER  = 2.5  # bloquée par le joueur depuis ce temps : coup de klaxon
  HONK_GAP    = 2.5  # au plus un coup de klaxon toutes les 2,5 s dans toute la ville

  attr_reader :drivers, :honks # honks : [[x, y]] coups de klaxon de cette image (son)

  def initialize(city, scenery, cars, seed: 99)
    @city = city
    @scenery = scenery
    @cars = cars # liste partagée avec le jeu
    @rng = Random.new(seed)
    @kmax = (city.width - City::ROAD) / City::PERIOD # indices de carrefours : 0..kmax
    @lmax = (city.height - City::ROAD) / City::PERIOD
    @drivers = []
    @honks = []
    @honk_cd = 0.0
    @kept = {}.compare_by_identity # voitures à ne jamais faire disparaître (missions)
  end

  def keep(car) = @kept[car] = true
  def unkeep(car) = @kept.delete(car)

  def driver_of(car) = @drivers.find { |d| d.car.equal?(car) }

  # Le joueur prend la voiture : le chauffeur s'en va.
  def release(car)
    @drivers.reject! { |d| d.car.equal?(car) }
  end

  def update(dt, map, player, peds, camera, driving)
    @dt = dt
    @honks.clear
    @honk_cd -= dt
    populate(player, camera)
    @drivers.each { |d| drive(d, dt, map, player, peds, driving) }
    # Chauffeur "perdu" (après un gros choc) : il abandonne la voiture.
    @drivers.reject! { |d| d.lost_time > 2.0 }
    despawn(player, camera, driving)
    drv_by_player.keep_if { |d, _| @drivers.include?(d) }
  end

  private

  # ------------------------------------------------------------ géométrie

  def center(kx, ky) = [kx * SPACING + HALF, ky * SPACING + HALF]
  def right(d) = [-d[1], d[0]]
  def left(d) = [d[1], -d[0]]
  def inside?(kx, ky) = kx.between?(0, @kmax) && ky.between?(0, @lmax)

  # Point d'entrée dans le carrefour pour une voiture allant dans la direction d.
  def entry_point(kx, ky, d)
    cx, cy = center(kx, ky)
    r = right(d)
    [cx - d[0] * HALF + r[0] * LANE, cy - d[1] * HALF + r[1] * LANE]
  end

  def exit_point(kx, ky, d)
    cx, cy = center(kx, ky)
    r = right(d)
    [cx + d[0] * HALF + r[0] * LANE, cy + d[1] * HALF + r[1] * LANE]
  end

  # Ligne d'arrêt : avant le passage piéton.
  def stop_point(kx, ky, d)
    ex, ey = entry_point(kx, ky, d)
    [ex - d[0] * (T + 3), ey - d[1] * (T + 3)]
  end

  # Courbe de Bézier (quadratique) entre deux points, pour les virages.
  def arc(a, b, d)
    # point de contrôle : là où se croisent les deux trajectoires droites
    k = (b[0] - a[0]) * d[0] + (b[1] - a[1]) * d[1]
    c = [a[0] + d[0] * k, a[1] + d[1] * k]
    (1..8).map do |i|
      t = i / 8.0
      u = 1 - t
      [u * u * a[0] + 2 * u * t * c[0] + t * t * b[0],
       u * u * a[1] + 2 * u * t * c[1] + t * t * b[1]]
    end
  end

  # ---------------------------------------------------------- itinéraire

  # Prépare l'approche du carrefour (kx, ky) en roulant dans la direction d.
  def plan(drv, kx, ky, d)
    drv.dir = d
    drv.kx = kx
    drv.ky = ky
    options = []
    options += [:straight] * 2 if inside?(kx + d[0], ky + d[1])
    options << :right if inside?(kx + right(d)[0], ky + right(d)[1])
    options << :left  if inside?(kx + left(d)[0], ky + left(d)[1])
    drv.turn = options.sample(random: @rng) || :straight
    drv.dir2 = { straight: d, right: right(d), left: left(d) }[drv.turn]
    drv.entry = entry_point(kx, ky, d)
    drv.stop = stop_point(kx, ky, d)
    drv.committed = false
    drv.stop_wait = 0.0
    drv.stop_done = false

    out = exit_point(kx, ky, drv.dir2)
    drv.path = if drv.turn == :straight
                 [drv.entry, out]
               else
                 # Virage à droite : on l'élargit un peu (la voiture ne braque
                 # pas assez pour un rayon de 16 px).
                 ext = drv.turn == :right ? 8 : 0
                 a = [drv.entry[0] - d[0] * ext, drv.entry[1] - d[1] * ext]
                 b = [out[0] + drv.dir2[0] * ext, out[1] + drv.dir2[1] * ext]
                 [a] + arc(a, b, d)
               end
  end

  # Arrivé à la sortie du carrefour : on vise le suivant.
  def next_leg(drv)
    d = drv.dir2
    plan(drv, drv.kx + d[0], drv.ky + d[1], d)
  end

  # --------------------------------------------------------------- conduite

  def drive(drv, dt, map, player, peds, driving)
    car = drv.car
    # point de passage atteint ?
    while drv.path.size > 1 && Gosu.distance(car.x, car.y, *drv.path.first) < REACH
      drv.path.shift
      drv.detour -= 1 if drv.detour.positive?
    end
    if drv.path.size == 1 && Gosu.distance(car.x, car.y, *drv.path.first) < REACH
      next_leg(drv)
    end
    tx, ty = drv.path.first

    # Volant : on vise le point de passage.
    want = Gosu.angle(car.x, car.y, tx, ty)
    diff = Gosu.angle_diff(car.angle, want)
    steer = (diff / 20.0).clamp(-1.0, 1.0)
    # très désorienté (gros choc) : le chauffeur se perd
    drv.lost_time = diff.abs > 100 ? drv.lost_time + dt : 0.0

    target, blocker, gap = target_speed(drv, player, peds, driving)
    # En train de dépasser : la file contournée est juste devant, on avance quand même.
    target = [target, 40.0].max if drv.detour.positive? && gap > -10
    try_overtake(drv, blocker, gap, dt)
    drv.stuck_time = car.speed.abs < 2 ? drv.stuck_time + dt : 0.0
    maybe_honk(drv, dt, drv_by_player[drv])
    v = car.speed
    if v < target - 4
      car.update(dt, map, throttle: 1, steer: steer)
    elsif v > target + 2 || target < 1
      car.update(dt, map, steer: steer, brake: true)
    else
      car.update(dt, map, steer: steer)
    end
  end

  def target_speed(drv, player, peds, driving)
    car = drv.car
    d = drv.dir
    fx = Math.sin(car.angle * Math::PI / 180)
    fy = -Math.cos(car.angle * Math::PI / 180)
    front_x = car.x + fx * car.length / 2
    front_y = car.y + fy * car.length / 2
    v = CRUISE

    # Distance (le long de la route) entre l'avant de la voiture et la ligne d'arrêt.
    to_stop = (drv.stop[0] - front_x) * d[0] + (drv.stop[1] - front_y) * d[1]
    drv.committed = true if to_stop < -2
    to_entry = (drv.entry[0] - front_x) * d[0] + (drv.entry[1] - front_y) * d[1]

    # Virage : on arrive doucement.
    if drv.turn != :straight
      turn_v = drv.turn == :right ? RIGHT_TURN_V : LEFT_TURN_V
      v = [v, Math.sqrt(turn_v**2 + 2 * DECEL * [to_entry, 0].max)].min
    end

    # Feu / STOP / priorité, tant qu'on n'est pas engagé dans le carrefour.
    unless drv.committed
      axis = d[0].zero? ? :ns : :ew
      must_stop = false
      if @scenery.lights_at?(drv.kx, drv.ky)
        light = @scenery.intersection_state(drv.kx, drv.ky, axis)
        # À l'orange, on ne passe que si l'on ne peut plus s'arrêter avant la ligne.
        can_stop = to_stop > car.speed**2 / (2 * Car::BRAKE * 0.9) + 2
        must_stop = light == :red || (light == :yellow && can_stop)
      elsif @scenery.stop_axis(drv.kx, drv.ky) == axis
        # STOP : arrêt complet à la ligne, puis on repart quand c'est libre.
        unless drv.stop_done
          if to_stop < 10 && car.speed.abs < 3
            drv.stop_wait += @dt
            drv.stop_done = drv.stop_wait > STOP_WAIT && cross_clear?(drv)
          end
          must_stop = !drv.stop_done
        end
      end
      must_stop ||= exit_blocked?(drv) # ne pas rester coincé au milieu du carrefour
      v = [v, stop_speed(to_stop - 4)].min if must_stop
    end

    # Tourne-à-gauche : on peut avancer jusqu'à l'entrée du carrefour, mais on
    # cède le passage à ceux d'en face tant qu'on n'a pas commencé à tourner.
    if drv.turn == :left && to_entry > -4 && oncoming?(drv)
      v = [v, stop_speed(to_entry - 2)].min
    end

    # Ce qu'il y a devant : voitures (et celle du joueur), piétons, joueur à pied.
    blocker = nil
    best = Float::INFINITY
    @cars.each do |o|
      next if o.equal?(car)
      next if (o.x - car.x).abs > 150 || (o.y - car.y).abs > 150

      # centre + coins de l'autre voiture : une voiture en travers (qui tourne)
      # occupe notre voie même si son centre est à côté.
      g = ([[o.x, o.y]] + o.corners).filter_map do |px, py|
        gap_ahead(car, fx, fy, px, py, car.width / 2 + 2, car.length / 2 + 12) # ~12 px d'écart à l'arrêt
      end.min
      next unless g
      # Voiture garée / abandonnée : on s'arrête plus loin pour pouvoir la contourner.
      g -= PARKED_GAP if o.speed.abs < 3 && !driver_of(o)
      next unless g < best

      best = g
      blocker = o
    end
    ped_gap = Float::INFINITY
    peds.each do |p|
      next if p.down?

      g = gap_ahead(car, fx, fy, p.x, p.y, car.width / 2 + 3, car.length / 2 + 7)
      ped_gap = [ped_gap, g].min if g
    end
    # Un piéton planté devant (coincé contre nous, perdu...) : après un moment,
    # on avance au pas et il est poussé sur le côté, sinon tout le monde attend.
    drv.ped_wait ||= 0.0
    if ped_gap < [best, 25].min && car.speed.abs < 3
      drv.ped_wait += @dt
    elsif ped_gap > 40
      drv.ped_wait = 0.0
    end
    best = [best, ped_gap].min unless drv.ped_wait > PED_PATIENCE && ped_gap < best
    by_player = blocker && blocker.equal?(driving) # bloqué par la voiture du joueur
    unless driving
      g = gap_ahead(car, fx, fy, player.x, player.y, car.width / 2 + 3, car.length / 2 + 7)
      if g && g < best
        best = g
        by_player = true # le joueur à pied est planté devant
      end
    end
    v = [v, stop_speed(best)].min if best.finite?
    v = [v, CREEP].min if drv.ped_wait > PED_PATIENCE # (au pas, même si la voie est libre)
    drv_by_player[drv] = by_player && best < 30
    [v, blocker, best]
  end

  # Klaxon : seulement quand c'est le joueur qui bloque (à pied ou en
  # voiture), avec un délai par voiture et une limite pour toute la ville.
  def maybe_honk(drv, dt, by_player)
    drv.honk_cd -= dt
    return unless by_player
    return if drv.stuck_time < HONK_AFTER || drv.honk_cd.positive? || @honk_cd.positive?

    @honks << [drv.car.x, drv.car.y]
    drv.honk_cd = @rng.rand(6.0..12.0)
    @honk_cd = HONK_GAP
  end

  # (par identité : un Struct change de "hash" quand ses champs changent)
  def drv_by_player = (@by_player ||= {}.compare_by_identity)

  # La sortie du carrefour est-elle encombrée par une voiture arrêtée ?
  def exit_blocked?(drv)
    ex, ey = exit_point(drv.kx, drv.ky, drv.dir2)
    d = drv.dir2
    r = right(d)
    @cars.any? do |o|
      next false if o.equal?(drv.car) || o.speed.abs > 20

      along = (o.x - ex) * d[0] + (o.y - ey) * d[1]
      side = (o.x - ex) * r[0] + (o.y - ey) * r[1]
      along.between?(-25, 45) && side.abs < 16
    end
  end

  # Coincé derrière une voiture immobile sans conducteur (garée, abandonnée,
  # accidentée) : on la dépasse par la voie d'en face si elle est libre.
  def try_overtake(drv, blocker, gap, dt)
    stopped = blocker && blocker.speed.abs < 3 && !driver_of(blocker) && gap < 30
    drv.blocked_time = stopped ? drv.blocked_time + dt : 0.0
    return unless drv.blocked_time > DETOUR_WAIT && drv.detour.zero? && !drv.committed

    d = drv.dir
    l = left(d)
    car = drv.car
    s_car = car.x * d[0] + car.y * d[1]
    s_obs = blocker.x * d[0] + blocker.y * d[1]
    s_stop = drv.stop[0] * d[0] + drv.stop[1] * d[1]
    lane = ->(s, shift) { [drv.stop[0] + d[0] * (s - s_stop) + l[0] * shift, drv.stop[1] + d[1] * (s - s_stop) + l[1] * shift] }
    s_obs = end_of_queue(drv, lane, s_obs) # plusieurs voitures garées à la suite
    return if [s_obs + 30, s_car + 70].max + 60 > s_stop - 10 # on se rabattrait dans le carrefour

    return unless lane_clear?(drv, lane, s_car, s_obs + 120)
    back_end = [s_obs + 30, s_car + 70].max + 60
    return unless return_clear?(drv, lane, s_obs, back_end)

    # Courbe en S : décalage progressif (lissé) vers la voie d'en face, puis retour.
    smooth = ->(t) { t * t * (3 - 2 * t) }
    out_pts = (1..5).map { |i| lane.(s_car + 12 * i, 2 * LANE * smooth.(i / 5.0)) }
    back_start = [s_obs + 30, s_car + 70].max
    back_pts = (1..5).map { |i| lane.(back_start + 12 * i, 2 * LANE * (1 - smooth.(i / 5.0))) }
    points = out_pts + back_pts
    drv.path.unshift(*points)
    drv.detour = points.size
    drv.blocked_time = 0.0
  end

  # Dernière voiture immobile d'une file sur notre voie, à partir de s.
  def end_of_queue(drv, lane, s)
    d = drv.dir
    lx, ly = lane.(0, 0)
    r = right(d)
    loop do
      nxt = @cars.find do |o|
        next false if o.equal?(drv.car) || o.speed.abs > 3

        so = o.x * d[0] + o.y * d[1]
        side = (o.x - lx) * r[0] + (o.y - ly) * r[1]
        side.abs < 16 && so > s + 1 && so < s + o.length + 25
      end
      return s unless nxt

      s = nxt.x * d[0] + nxt.y * d[1]
    end
  end

  # Notre voie est-elle libre là où l'on va se rabattre ? (hors voitures
  # garées que l'on contourne)
  def return_clear?(drv, lane, s0, s1)
    d = drv.dir
    r = right(d)
    lx, ly = lane.(0, 0)
    @cars.none? do |o|
      next false if o.equal?(drv.car)
      next false if o.speed.abs < 3 && !driver_of(o) && (o.x * d[0] + o.y * d[1]) <= s0 + 1 # la file contournée

      s = o.x * d[0] + o.y * d[1]
      side = (o.x - lx) * r[0] + (o.y - ly) * r[1]
      side.abs < 20 && s > s0 - 10 && s < s1 + o.length
    end
  end

  # Voie d'en face libre entre s0 et s1 (le long de notre direction) ?
  def lane_clear?(drv, lane, s0, s1)
    d = drv.dir
    ox, oy = lane.(0, 2 * LANE)
    l = left(d)
    @cars.none? do |o|
      next false if o.equal?(drv.car)

      s = o.x * d[0] + o.y * d[1]
      side = (o.x - ox) * l[0] + (o.y - oy) * l[1]
      next false unless side.abs < 18

      if o.speed.abs < 3
        s > s0 - o.length && s < s1 + o.length # garée sur le passage
      else
        s > s0 - 60 && s < s1 + 150 + o.speed.abs # arrive en face
      end
    end
  end

  # Distance libre devant, si l'objet (x, y) est dans notre couloir.
  def gap_ahead(car, fx, fy, x, y, half_width, margin)
    rx = x - car.x
    ry = y - car.y
    return nil if rx.abs > 150 || ry.abs > 150

    front = rx * fx + ry * fy
    side = rx * -fy + ry * fx
    return nil unless front.positive? && side.abs < half_width

    front - margin
  end

  # Vitesse qui permet encore de s'arrêter sur la distance donnée.
  def stop_speed(dist)
    return 0.0 if dist <= 0

    Math.sqrt(2 * DECEL * dist)
  end

  # Au STOP : personne dans le carrefour, ni personne qui y arrive.
  def cross_clear?(drv)
    cx, cy = center(drv.kx, drv.ky)
    @cars.none? do |o|
      next false if o.equal?(drv.car)

      dx = o.x - cx
      dy = o.y - cy
      dist = Math.hypot(dx, dy)
      next true if dist < HALF + 6 # dans le carrefour
      next false if dist > 150 || o.speed.abs < 5

      dx * o.vx + dy * o.vy < 0 # s'en approche
    end
  end

  # Tourner à gauche : on laisse passer ceux d'en face.
  def oncoming?(drv)
    cx, cy = center(drv.kx, drv.ky)
    d = drv.dir
    r = right(d)
    @cars.any? do |o|
      next false if o.equal?(drv.car) || o.speed.abs < 5

      ofx = Math.sin(o.angle * Math::PI / 180)
      ofy = -Math.cos(o.angle * Math::PI / 180)
      next false unless ofx * -d[0] + ofy * -d[1] > 0.7 # roule vers nous

      along = (o.x - cx) * d[0] + (o.y - cy) * d[1]   # de l'autre côté du carrefour
      side = (o.x - cx) * r[0] + (o.y - cy) * r[1]
      along > -HALF && along < 170 && side.abs < HALF + 8
    end
  end

  # ------------------------------------------------------- apparition

  def populate(player, camera)
    return if @drivers.size >= MAX_CARS

    10.times do
      kx = @rng.rand(0..@kmax)
      ky = @rng.rand(0..@lmax)
      d = DIRS.sample(random: @rng)
      nkx = kx + d[0]
      nky = ky + d[1]
      next unless inside?(nkx, nky)

      ax, ay = exit_point(kx, ky, d)
      bx, by = stop_point(nkx, nky, d)
      f = @rng.rand(0.1..0.7)
      x = ax + (bx - ax) * f
      y = ay + (by - ay) * f
      next if Gosu.distance(x, y, player.x, player.y) > SPAWN_MAX
      next if camera.sees?(x, y, 40) # hors écran
      next if @cars.any? { |c| Gosu.distance(c.x, c.y, x, y) < 70 }

      car = if @rng.rand < VAN_SHARE
              Car.new(x, y, Gosu.angle(0, 0, *d), Textures::VAN_COLORS.sample(random: @rng), :van)
            else
              Car.new(x, y, Gosu.angle(0, 0, *d), Textures::CAR_COLORS.sample(random: @rng))
            end
      car.vx = d[0] * CRUISE * 0.6
      car.vy = d[1] * CRUISE * 0.6
      @cars << car
      drv = Driver.new(car, d, 0, 0, :straight, d, nil, nil, [], false, 0.0, 0.0, 0, 0.0, 0.0)
      plan(drv, nkx, nky, d)
      @drivers << drv
      return
    end
  end

  # Les voitures loin du joueur (et hors écran) disparaissent.
  def despawn(player, camera, driving)
    stuck = @drivers.select { |d| d.stuck_time > STUCK_LIMIT }.map(&:car)
    @cars.reject! do |c|
      next false if c.equal?(driving) || @kept.key?(c)
      next false if camera.sees?(c.x, c.y, 60)
      next false if Gosu.distance(c.x, c.y, player.x, player.y) < DESPAWN && !stuck.include?(c)

      release(c)
      @on_remove&.call(c)
      true
    end
  end

  public

  # Appelé quand une voiture disparaît (pour nettoyer les traces de pneus...).
  def on_remove(&block)
    @on_remove = block
  end
end
