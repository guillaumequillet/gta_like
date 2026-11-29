require_relative "textures"

# Véhicule (voiture ou camionnette) à la physique "arcade" : inertie,
# adhérence latérale, frein à main.
#
# Angle façon Gosu : 0 = vers le haut, sens horaire, en degrés.
# On décompose la vitesse en une partie "avant" (dans l'axe de la voiture)
# et une partie "latérale" que les pneus freinent fortement : quand
# l'adhérence baisse (frein à main), la voiture glisse = dérapage.
class Car
  WIDTH  = 20 # voiture : carrosserie, en pixels monde (le piéton fait ~10 px d'épaules)
  LENGTH = 40

  # Types de véhicules : dimensions, performances, masse (pour les chocs),
  # rayon des roues.
  TYPES = {
    car: { width: WIDTH, length: LENGTH, max_speed: 260.0, accel: 150.0, mass: 1.0, wheel: 3.6, health: 100.0 },
    van: { width: 22, length: 52, max_speed: 200.0, accel: 105.0, mass: 1.8, wheel: 4.2, health: 140.0 }
  }.freeze

  # Dégâts : à 0 de santé le moteur prend feu, et la voiture explose
  # BURN_TIME secondes plus tard. Il reste une carcasse calcinée.
  BURN_TIME = 4.0
  WRECK_COLOR = [52, 48, 46, 255].freeze

  MAX_SPEED  = 260.0 # px/s en marche avant
  MAX_REVERSE = 70.0
  BRAKE      = 320.0
  REVERSE_ACCEL = 90.0
  ROLL_DRAG  = 45.0  # ralentissement sans gaz
  HANDBRAKE  = 220.0
  TURN_RATE  = 160.0 # degrés/s au maximum
  GRIP       = 9.0   # adhérence latérale normale (plus grand = moins de glisse)
  DRIFT_GRIP = 1.4   # adhérence avec le frein à main
  BOUNCE     = 0.3   # vitesse conservée (inversée) en tapant un mur
  SPIN_DAMP  = 3.0   # amortissement de la rotation après un choc
  SKID_SLIP  = 55.0  # glissade latérale (px/s) au-delà de laquelle les pneus marquent

  WHEEL_RADIUS = TYPES[:car][:wheel] # rayon des roues de la voiture (modèle 3D)
  STEER_MAX = 26 * Math::PI / 180 # braquage maximal des roues avant (affichage)

  attr_reader :x, :y, :angle, :color
  attr_reader :kind, :width, :length, :mass, :inertia, :max_speed
  attr_accessor :vx, :vy, :spin # spin : rotation en degrés/s (chocs, tête-à-queue)
  attr_accessor :impact # plus forte vitesse d'impact contre un mur depuis la dernière lecture (son)

  # Affichage : angle de rotation des roues et braquage des roues avant (radians).
  attr_reader :wheel_spin, :wheel_steer

  # Pneus qui marquent le sol : roues arrière (glisse) / avant (blocage au freinage).
  attr_reader :rear_skid, :front_skid

  # kind : :car (voiture) ou :van (camionnette)
  def initialize(x, y, angle, color, kind = :car)
    @color = color
    @kind = kind
    spec = TYPES.fetch(kind)
    @width = spec[:width]
    @length = spec[:length]
    @max_speed = spec[:max_speed]
    @accel = spec[:accel]
    @mass = spec[:mass]
    @wheel_r = spec[:wheel]
    @max_health = spec[:health]
    @health = @max_health
    @burn_t = 0.0
    @wreck_t = 0.0
    @wrecked = false
    # moment d'inertie d'un rectangle plein (pour les chocs)
    @inertia = @mass * (@width**2 + @length**2) / 12.0
    @x = x.to_f
    @y = y.to_f
    @angle = angle.to_f
    @vx = 0.0
    @vy = 0.0
    @spin = 0.0
    @impact = 0.0
    @wheel_spin = 0.0
    @wheel_steer = 0.0
    @rear_skid = false
    @front_skid = false
  end

  # Vitesse signée dans l'axe de la voiture (négative en marche arrière).
  def speed = @vx * fwd_x + @vy * fwd_y

  # ------------------------------------------------------------ dégâts

  attr_reader :health, :burn_t, :wreck_t

  def health_ratio = @health / @max_health
  def burning? = @health <= 0 && !@wrecked
  def wrecked? = @wrecked

  def damage(amount)
    return if @wrecked || amount <= 0

    @health = [@health - amount, 0.0].max
  end

  # Feu et explosion. Renvoie true à l'image où la voiture explose.
  def update_fire(dt)
    if @wrecked
      @wreck_t += dt
      return false
    end
    return false unless burning?

    @burn_t += dt
    return false if @burn_t < BURN_TIME

    @wrecked = true
    @color = WRECK_COLOR # carrosserie calcinée
    true
  end

  # throttle : 1 = gaz, -1 = frein / marche arrière, 0 = rien
  #            (valeurs intermédiaires : gâchettes de manette, dosage progressif)
  # steer    : -1 = gauche, 1 = droite (valeurs intermédiaires possibles)
  # brake    : freine jusqu'à l'arrêt, sans passer en marche arrière (IA)
  def update(dt, map, throttle: 0, steer: 0, handbrake: false, brake: false)
    if @wrecked # carcasse : plus de moteur, elle glisse et s'arrête
      throttle = 0
      steer = 0
      handbrake = true
    end
    # moteur abîmé : un peu moins de vitesse de pointe
    top_speed = @max_speed * (0.7 + 0.3 * health_ratio)
    fx = fwd_x
    fy = fwd_y
    rx = -fy # vecteur "droite" de la voiture
    ry = fx
    vf = @vx * fx + @vy * fy
    vl = @vx * rx + @vy * ry

    if handbrake
      vf = approach(vf, 0, HANDBRAKE * dt)
    elsif brake
      vf = approach(vf, 0, BRAKE * dt)
    elsif throttle.positive?
      t = [throttle, 1].min
      vf = vf < 0 ? approach(vf, 0, BRAKE * dt * t) : [vf + @accel * dt * t, [top_speed, vf].max].min
    elsif throttle.negative?
      t = [-throttle, 1].min
      vf = vf > 10 ? approach(vf, 0, BRAKE * dt * t) : [vf - REVERSE_ACCEL * dt * t, -MAX_REVERSE].max
    else
      vf = approach(vf, 0, ROLL_DRAG * dt)
    end
    # Traces de pneus : glissade latérale, ou roues bloquées au freinage.
    braking = (throttle < -0.5 && vf > 60) || (handbrake && vf.abs > 40) || (brake && vf > 150)
    @rear_skid  = vl.abs > SKID_SLIP || braking
    @front_skid = braking && !handbrake

    vl *= Math.exp(-(handbrake ? DRIFT_GRIP : GRIP) * dt)

    # On recompose la vitesse avec l'ANCIENNE orientation : la voiture tourne,
    # mais son élan reste un instant dans l'ancienne direction (glisse).
    @vx = fx * vf + rx * vl
    @vy = fy * vf + ry * vl

    # Roues : elles tournent selon la distance parcourue, et les roues avant
    # braquent (en douceur) selon le volant.
    @wheel_spin = (@wheel_spin + vf * dt / @wheel_r) % (2 * Math::PI)
    @wheel_steer += (steer.clamp(-1, 1) * STEER_MAX - @wheel_steer) * [dt * 12, 1.0].min

    # Direction : on ne tourne qu'en roulant, à l'envers en marche arrière,
    # et un peu moins vite à haute vitesse.
    unless steer.zero?
      factor = (vf / 60.0).clamp(-1.0, 1.0) * (1 - 0.35 * [vf.abs / @max_speed, 1].min)
      factor *= 1.3 if handbrake
      old = @angle
      @angle = (@angle + steer * TURN_RATE * factor * dt) % 360
      @angle = old if collides?(map, @x, @y)
    end

    # Rotation due aux chocs, qui s'amortit.
    unless @spin.zero?
      old = @angle
      @angle = (@angle + @spin * dt) % 360
      if collides?(map, @x, @y)
        @angle = old
        @spin = 0.0
      end
      @spin *= Math.exp(-SPIN_DAMP * dt)
      @spin = 0.0 if @spin.abs < 1
    end

    move(dt, map)
  end

  # Les 4 coins de la carrosserie, dans le monde.
  def corners
    hw = @width / 2.0
    hl = @length / 2.0
    [[-hw, hl], [hw, hl], [hw, -hl], [-hw, -hl]].map { |s, f| to_world(s, f) }
  end

  # Axes de la voiture (vecteurs unitaires) : avant et droite.
  def axes = [[fwd_x, fwd_y], [-fwd_y, fwd_x]]

  # Position des roues : [arrière gauche, arrière droite, avant gauche, avant droite].
  def wheels
    s = @width / 2.0 - 2
    f = @length * 0.3
    [[-s, -f], [s, -f], [-s, f], [s, f]].map { |side, front| to_world(side, front) }
  end

  # Déplace la voiture si la place est libre (séparation après un choc).
  def try_push(dx, dy, map)
    return false if collides?(map, @x + dx, @y + dy)

    @x += dx
    @y += dy
    true
  end

  # Le point (px, py) est-il dans la carrosserie (+ marge) ?
  def contains?(px, py, margin = 0)
    side, front = to_local(px, py)
    side.abs <= @width / 2.0 + margin && front.abs <= @length / 2.0 + margin
  end

  # Repère de la voiture : side > 0 vers sa droite, front > 0 vers son avant.
  def to_world(side, front)
    [@x - fwd_y * side + fwd_x * front, @y + fwd_x * side + fwd_y * front]
  end

  def to_local(px, py)
    dx = px - @x
    dy = py - @y
    [dx * -fwd_y + dy * fwd_x, dx * fwd_x + dy * fwd_y]
  end

  private

  def fwd_x = Math.sin(@angle * Math::PI / 180)
  def fwd_y = -Math.cos(@angle * Math::PI / 180)

  # Déplacement axe par axe : on rebondit sur l'axe bloqué seulement.
  def move(dt, map)
    nx = @x + @vx * dt
    if collides?(map, nx, @y)
      @impact = [@impact, @vx.abs].max
      @vx *= -BOUNCE
    else
      @x = nx
    end
    ny = @y + @vy * dt
    if collides?(map, @x, ny)
      @impact = [@impact, @vy.abs].max
      @vy *= -BOUNCE
    else
      @y = ny
    end
  end

  # Coins + milieux des côtés de la carrosserie.
  PROBES = [-1, 0, 1].product([-1, 0, 1]).reject { |a, b| a.zero? && b.zero? }.freeze

  def collides?(map, cx, cy)
    fx = Math.sin(@angle * Math::PI / 180)
    fy = -Math.cos(@angle * Math::PI / 180)
    hw = @width / 2.0
    hl = @length / 2.0
    hit = PROBES.any? do |sx, sl|
      # sx : côté (droite +), sl : longueur (avant +)
      px = cx + -fy * sx * hw + fx * sl * hl
      py = cy + fx * sx * hw + fy * sl * hl
      map.solid_at?(px, py)
    end
    return true if hit

    # Poteaux et troncs : trop fins pour les points de contrôle, on teste
    # donc s'ils touchent la carrosserie (rectangle élargi de leur rayon).
    map.obstacles_near(cx, cy, hl + 4).any? do |ox, oy, r|
      dx = ox - cx
      dy = oy - cy
      side  = dx * -fy + dy * fx
      front = dx * fx + dy * fy
      side.abs <= hw + r && front.abs <= hl + r
    end
  end

  def approach(value, target, step)
    value < target ? [value + step, target].min : [value - step, target].max
  end
end
