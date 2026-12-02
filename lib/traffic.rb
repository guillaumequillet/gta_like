require_relative "car"

# Circulation automatique.
#
# Les routes forment une grille de carrefours (kx, ky), reliés par des
# tronçons (City#link? : pas au-dessus de la rivière, sauf sur les ponts). Une voiture roule sur
# la voie de droite vers le carrefour suivant, où elle va tout droit, tourne
# à gauche ou à droite (choisi à l'avance, pour ralentir à temps).
#
# Conduite : la voiture utilise la même physique que celle du joueur ;
# le "chauffeur" règle juste gaz / frein / volant pour suivre des points de
# passage, à une vitesse cible = la plus petite de plusieurs contraintes
# (croisière, virage, feu, voiture ou piéton devant, priorité à gauche).
class Traffic
  T        = Config::TILE

  CRUISE       = 100.0 # px/s (~60 km/h)
  RIGHT_TURN_V = 32.0
  LEFT_TURN_V  = 45.0
  DECEL        = 140.0 # freinage "confortable" pour calculer les vitesses cibles
  REACH        = 10.0  # distance pour valider un point de passage

  MAX_CARS = 16
  VAN_SHARE = 0.25 # proportion de camionnettes dans la circulation
  SPAWN_MAX = 650
  DESPAWN   = 1000

  # Un chauffeur et son trajet vers le carrefour (kx, ky) :
  #   step / step2 : pas dans la grille en arrivant / en repartant (diagonale : (±1, ±1))
  #   dir / dir2 : les mêmes directions en vecteurs unitaires ; turn : :straight, :left, :right
  #   lane : voie en arrivant (0 = la plus proche du milieu, sur l'avenue 0 ou 1) ;
  #   lane2 : voie en repartant ; exit : sortie du carrefour
  #   entry, stop : entrée du carrefour, ligne d'arrêt ; path : points de passage
  #   committed : engagé dans le carrefour (on ne s'arrête plus au feu)
  #   detour : points de dépassement restant en tête du trajet (0 = aucun)
  #   stop_wait / stop_done : arrêt marqué au STOP
  #   blocked_by_player : le joueur (à pied ou en voiture) bloque le passage
  #   *_time / *_wait : chronomètres (secondes)
  Driver = Struct.new(:car, :dir, :kx, :ky, :turn, :dir2, :entry, :stop, :path, :step, :step2, :lane, :lane2, :exit,
                      :committed, :detour, :stop_wait, :stop_done, :blocked_by_player,
                      :lost_time, :blocked_time, :stuck_time, :honk_cd, :ped_wait,
                      keyword_init: true)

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

  # Appelé quand une voiture disparaît (pour nettoyer les traces de pneus...).
  def on_remove(&block)
    @on_remove = block
  end

  def update(dt, map, player, peds, camera, driving)
    @honks.clear
    @honk_cd -= dt
    populate(player, camera)
    @drivers.each { |d| drive(d, dt, map, player, peds, driving) }
    # Chauffeur "perdu" (après un gros choc) : il abandonne la voiture.
    @drivers.reject! { |d| d.lost_time > 2.0 }
    despawn(player, camera, driving)
  end

  private

  # ------------------------------------------------------------ géométrie

  def center(kx, ky) = @city.intersection_center(kx, ky)
  def right(d) = [-d[1], d[0]]
  def left(d) = [d[1], -d[0]]

  # Direction (vecteur unitaire) du tronçon qui part de (kx, ky) avec le pas g.
  def unit(kx, ky, g)
    ax, ay = center(kx, ky)
    bx, by = center(kx + g[0], ky + g[1])
    len = Math.hypot(bx - ax, by - ay)
    [(bx - ax) / len, (by - ay) / len]
  end

  # Tronçon : nombre de voies par sens, et décalage (px, vers la droite du
  # sens de marche) du milieu de la voie n° lane (0 = la plus au centre).
  def lanes(ky, g) = @city.lanes(ky, *g)

  def lane_offset(kx, ky, g, lane)
    w = @city.road_width(kx, ky, *g)
    m = @city.median_width(ky, *g)
    n = lanes(ky, g)
    m / 2.0 + (w - m) / (2.0 * n) * (lane + 0.5)
  end

  def lane_width(kx, ky, g) = (@city.road_width(kx, ky, *g) - @city.median_width(ky, *g)) / (2.0 * lanes(ky, g))

  # Point d'entrée dans le carrefour (kx, ky) en arrivant avec le pas g, voie lane.
  def entry_point(kx, ky, g, lane)
    cx, cy = center(kx, ky)
    d = unit(kx - g[0], ky - g[1], g)
    back = @city.entry_dist(kx, ky, -g[0], -g[1])
    off = lane_offset(kx, ky, g, lane)
    r = right(d)
    [cx - d[0] * back + r[0] * off, cy - d[1] * back + r[1] * off]
  end

  # Point de sortie du carrefour en repartant avec le pas g, voie lane.
  def exit_point(kx, ky, g, lane)
    cx, cy = center(kx, ky)
    d = unit(kx, ky, g)
    out = @city.entry_dist(kx, ky, *g)
    off = lane_offset(kx, ky, g, lane)
    r = right(d)
    [cx + d[0] * out + r[0] * off, cy + d[1] * out + r[1] * off]
  end

  # Ligne d'arrêt : avant le passage piéton.
  def stop_point(kx, ky, g, lane)
    ex, ey = entry_point(kx, ky, g, lane)
    d = unit(kx - g[0], ky - g[1], g)
    [ex - d[0] * (T + 3), ey - d[1] * (T + 3)]
  end

  # Courbe de Bézier (quadratique) de a (direction d) vers b (direction d2) :
  # le point de contrôle est là où se croisent les deux trajectoires droites.
  def arc(a, b, d, d2)
    det = d[0] * d2[1] - d[1] * d2[0]
    return [b] if det.abs < 1e-6

    k = ((b[0] - a[0]) * d2[1] - (b[1] - a[1]) * d2[0]) / det
    c = [a[0] + d[0] * k, a[1] + d[1] * k]
    (1..8).map do |i|
      t = i / 8.0
      u = 1 - t
      [u * u * a[0] + 2 * u * t * c[0] + t * t * b[0],
       u * u * a[1] + 2 * u * t * c[1] + t * t * b[1]]
    end
  end

  # ---------------------------------------------------------- itinéraire

  # Les sorties possibles en arrivant avec la direction d : tout droit, à
  # droite ou à gauche (pas de demi-tour ni de virage trop serré).
  def turn_options(kx, ky, g, d)
    @city.arms(kx, ky).filter_map do |g2|
      next if g2 == [-g[0], -g[1]]

      d2 = unit(kx, ky, g2)
      dot = d[0] * d2[0] + d[1] * d2[1]
      cross = d[0] * d2[1] - d[1] * d2[0]
      next if dot < -0.3

      turn = if dot > 0.85 then :straight
             elsif cross.positive? then :right
             else :left
             end
      [g2, turn]
    end
  end

  # Prépare l'approche du carrefour (kx, ky) en arrivant avec le pas g.
  def plan(drv, kx, ky, g)
    d = unit(kx - g[0], ky - g[1], g)
    drv.step = g
    drv.dir = d
    drv.kx = kx
    drv.ky = ky
    options = turn_options(kx, ky, g, d)
    options += options.select { |_, t| t == :straight } # tout droit : plus souvent
    g2, turn = options.sample(random: @rng) || [g, :straight]
    drv.turn = turn
    drv.step2 = g2
    drv.dir2 = unit(kx, ky, g2)
    # voie : à droite pour tourner à droite, au centre pour tourner à gauche
    n_in = lanes(ky, g)
    n_out = lanes(ky, g2)
    drv.lane = case turn
               when :right then n_in - 1
               when :left then 0
               else (drv.lane || 0).clamp(0, n_in - 1)
               end
    drv.lane2 = case turn
                when :right then n_out - 1
                when :left then 0
                else drv.lane.clamp(0, n_out - 1)
                end
    drv.entry = entry_point(kx, ky, g, drv.lane)
    drv.stop = stop_point(kx, ky, g, drv.lane)
    drv.committed = false
    drv.stop_wait = 0.0
    drv.stop_done = false

    out = exit_point(kx, ky, g2, drv.lane2)
    drv.exit = out
    drv.path = if turn == :straight
                 [drv.entry, out]
               else
                 # Virage à droite : on l'élargit un peu (la voiture ne braque
                 # pas assez pour un petit rayon).
                 ext = turn == :right ? 8 : 0
                 d2 = drv.dir2
                 a = [drv.entry[0] - d[0] * ext, drv.entry[1] - d[1] * ext]
                 b = [out[0] + d2[0] * ext, out[1] + d2[1] * ext]
                 [a] + arc(a, b, d, d2)
               end
  end

  # Arrivé à la sortie du carrefour : on vise le suivant.
  def next_leg(drv)
    g = drv.step2
    drv.lane = drv.lane2
    plan(drv, drv.kx + g[0], drv.ky + g[1], g)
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

    target, blocker, gap = target_speed(drv, dt, player, peds, driving)
    # En train de dépasser : la file contournée est juste devant, on avance quand même.
    target = [target, 40.0].max if drv.detour.positive? && gap > -10
    try_overtake(drv, blocker, gap, dt)
    drv.stuck_time = car.speed.abs < 2 ? drv.stuck_time + dt : 0.0
    maybe_honk(drv, dt)
    v = car.speed
    if v < target - 4
      car.update(dt, map, throttle: 1, steer: steer)
    elsif v > target + 2 || target < 1
      car.update(dt, map, steer: steer, brake: true)
    else
      car.update(dt, map, steer: steer)
    end
  end

  def target_speed(drv, dt, player, peds, driving)
    car = drv.car
    d = drv.dir
    fx, fy = car.forward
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
      axis = Scenery.axis_of(*drv.step)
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
            drv.stop_wait += dt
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
    if ped_gap < [best, 25].min && car.speed.abs < 3
      drv.ped_wait += dt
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
    drv.blocked_by_player = by_player && best < 30
    [v, blocker, best]
  end

  # Klaxon : seulement quand c'est le joueur qui bloque (à pied ou en
  # voiture), avec un délai par voiture et une limite pour toute la ville.
  def maybe_honk(drv, dt)
    drv.honk_cd -= dt
    return unless drv.blocked_by_player
    return if drv.stuck_time < HONK_AFTER || drv.honk_cd.positive? || @honk_cd.positive?

    @honks << [drv.car.x, drv.car.y]
    drv.honk_cd = @rng.rand(6.0..12.0)
    @honk_cd = HONK_GAP
  end

  # La sortie du carrefour est-elle encombrée par une voiture arrêtée ?
  def exit_blocked?(drv)
    ex, ey = drv.exit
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
    # on se décale vers la gauche : voie d'en face, ou l'autre voie de l'avenue
    # (vers la droite si l'on est déjà sur celle du centre)
    pk = [drv.kx - drv.step[0], drv.ky - drv.step[1]]
    shift = if lanes(drv.ky, drv.step) == 1 then 2 * lane_offset(*pk, drv.step, 0)
            elsif drv.lane.zero? then -lane_width(*pk, drv.step)
            else lane_width(*pk, drv.step)
            end
    s_car = car.x * d[0] + car.y * d[1]
    s_obs = blocker.x * d[0] + blocker.y * d[1]
    s_stop = drv.stop[0] * d[0] + drv.stop[1] * d[1]
    lane = ->(s, shift) { [drv.stop[0] + d[0] * (s - s_stop) + l[0] * shift, drv.stop[1] + d[1] * (s - s_stop) + l[1] * shift] }
    s_obs = end_of_queue(drv, lane, s_obs) # plusieurs voitures garées à la suite
    return if [s_obs + 30, s_car + 70].max + 60 > s_stop - 10 # on se rabattrait dans le carrefour

    return unless lane_clear?(drv, lane, s_car, s_obs + 120, shift)
    back_end = [s_obs + 30, s_car + 70].max + 60
    return unless return_clear?(drv, lane, s_obs, back_end)

    # Courbe en S : décalage progressif (lissé) vers la voie d'en face, puis retour.
    smooth = ->(t) { t * t * (3 - 2 * t) }
    out_pts = (1..5).map { |i| lane.(s_car + 12 * i, shift * smooth.(i / 5.0)) }
    back_start = [s_obs + 30, s_car + 70].max
    back_pts = (1..5).map { |i| lane.(back_start + 12 * i, shift * (1 - smooth.(i / 5.0))) }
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
  def lane_clear?(drv, lane, s0, s1, shift)
    d = drv.dir
    ox, oy = lane.(0, shift)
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
      next true if dist < [@city.half_x(drv.kx), @city.half_y(drv.ky)].max + 6 # dans le carrefour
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

      ofx, ofy = o.forward
      next false unless ofx * -d[0] + ofy * -d[1] > 0.7 # roule vers nous

      along = (o.x - cx) * d[0] + (o.y - cy) * d[1]   # de l'autre côté du carrefour
      side = (o.x - cx) * r[0] + (o.y - cy) * r[1]
      half = @city.road_width(drv.kx, drv.ky, *drv.step) / 2.0
      along > -half && along < 170 && side.abs < half + 8
    end
  end

  # ------------------------------------------------------- apparition

  def populate(player, camera)
    return if @drivers.size >= MAX_CARS

    10.times do
      kx = @rng.rand(0..@city.blocks_x)
      ky = @rng.rand(0..@city.blocks_y)
      g = @city.arms(kx, ky).sample(random: @rng)
      next unless g

      nkx = kx + g[0]
      nky = ky + g[1]
      lane = @rng.rand(lanes(ky, g))
      d = unit(kx, ky, g)
      ax, ay = exit_point(kx, ky, g, lane)
      bx, by = stop_point(nkx, nky, g, lane)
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
      drv = Driver.new(car: car, detour: 0, lost_time: 0.0, blocked_time: 0.0, stuck_time: 0.0,
                       honk_cd: 0.0, ped_wait: 0.0, lane: lane)
      plan(drv, nkx, nky, g)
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
end
