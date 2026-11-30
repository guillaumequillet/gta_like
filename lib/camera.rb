require_relative "geom"

# Caméra "poursuite" (façon GTA 3) : derrière et au-dessus du joueur (ou de
# sa voiture), on voit l'horizon.
#
# Le stick droit la fait tourner autour du joueur et l'incline. En voiture,
# relâché, elle revient doucement derrière ; à pied, elle reste où on l'a
# mise (on se déplace par rapport à elle). Un mur derrière elle la fait
# pivoter vers le côté libre, ou se rapprocher.
class Camera
  FOV       = 60.0   # angle de vue vertical (degrés)
  VIEW_DIST = 1100.0 # distance d'affichage (brouillard juste avant)

  # Taille des "gros pixels" (2 = image de 640 x 360, 3 = 427 x 240,
  # 4 = 320 x 180 très pixelisé). F6 les fait défiler.
  PIXEL_SIZES = [2.0, 3.0, 4.0].freeze

  # Distance derrière, hauteur, point visé devant, vitesse de rappel.
  CHASE_CAR  = { back: 58.0, up: 30.0, ahead: 40.0, follow: 3.5 }.freeze
  CHASE_FOOT = { back: 52.0, up: 26.0, ahead: 22.0, follow: 5.0 }.freeze # personnage chibi, plus petit

  ORBIT_SPEED  = 160.0 # degrés/s, stick à fond
  ORBIT_RETURN = 0.4   # secondes sans toucher le stick avant le retour derrière
  ORBIT_BACK   = 3.0   # vitesse du retour (plus grand = plus rapide)
  PITCH_SPEED  = 70.0  # degrés/s : le stick droit (haut / bas) incline la caméra
  ELEVATION    = (5.0..80.0) # angle au-dessus de l'horizon : du ras du sol à la vue plongeante
  FOOT_ELEVATION_MAX = 38.0 # à pied, pas trop plongeante : les personnages sont des images plates
  DODGE_STEPS = (1..6).flat_map { |i| [i * 15.0, -i * 15.0] }.freeze # jusqu'à 90° de chaque côté

  attr_reader :x, :y       # le joueur suivi
  attr_reader :heading     # direction du regard (angle Gosu)
  attr_reader :eye, :target # [x, y, z] de l'œil et du point visé
  attr_reader :pixel_size, :orbit

  # map : répond à building_at?(x, y) (les murs que la caméra évite).
  def initialize(map, x, y, heading)
    @map = map
    @x = x.to_f
    @y = y.to_f
    @heading = heading.to_f
    @pixel_size = PIXEL_SIZES.first
    @eye = [x, y, 40.0]
    @target = [x, y, 0.0]
    @follow = @heading # direction "derrière" visée
    @orbit = 0.0       # rotation au stick droit autour du joueur (degrés)
    @pitch = 0.0       # inclinaison au stick droit (degrés)
    @yaw_idle = 0.0    # temps sans toucher le stick
    @pitch_idle = 0.0
    @dodge = 0.0       # pivot pour éviter un mur (degrés)
  end

  def next_pixel_size
    @pixel_size = PIXEL_SIZES[(PIXEL_SIZES.index(@pixel_size) + 1) % PIXEL_SIZES.size]
  end

  # Se place d'emblée derrière (en montant dans une voiture).
  def snap_behind(angle)
    @follow = angle
    @orbit = 0.0
  end

  # Garde l'orientation actuelle (en descendant de voiture).
  def keep_direction
    @follow = @heading
    @orbit = 0.0
  end

  # Direction dans le monde d'une commande relative à l'écran (dx : droite,
  # dy : bas) : haut = s'éloigner de la caméra, gauche = gauche de l'écran.
  def to_world(dx, dy)
    fx, fy = Geom.forward(@heading)
    rx, ry = Geom.right(@heading)
    [rx * dx - fx * dy, ry * dx - fy * dy]
  end

  # px, py : le joueur ; car : sa voiture, ou nil à pied ; stick : [x, y] du
  # stick droit.
  def update(dt, px, py, car, stick)
    set = car ? CHASE_CAR : CHASE_FOOT
    # En voiture, la caméra se replace derrière elle.
    if car
      diff = Gosu.angle_diff(@follow, car.angle)
      @follow = (@follow + diff * (1 - Math.exp(-set[:follow] * dt))) % 360
    end
    update_orbit(dt, car, stick)
    speed = car ? Math.hypot(car.vx, car.vy) : 0.0
    # La caméra est sur un arc de cercle autour du joueur : distance fixe,
    # angle au-dessus de l'horizon réglable au stick droit (haut / bas).
    base = Math.atan2(set[:up], set[:back]) * 180 / Math::PI
    # butée haute : à pied, limitée (en descendant de voiture, la caméra s'y
    # ramène en douceur au lieu de sauter)
    top = car ? ELEVATION.max : FOOT_ELEVATION_MAX
    @elev_max ||= top
    @elev_max += (top - @elev_max) * (1 - Math.exp(-4.0 * dt))
    @pitch = @pitch.clamp(ELEVATION.min - base, [@elev_max - base, ELEVATION.min - base].max) # pas de zone morte aux butées
    elev = Geom.rad(base + @pitch)
    dist = Math.hypot(set[:up], set[:back]) + speed * 0.08
    # Mur juste derrière : la caméra pivote vers le côté libre le plus
    # proche (comme dans GTA) plutôt que de se coller au joueur.
    desired = (@follow + @orbit) % 360
    @dodge += (wall_dodge(px, py, desired, dist * Math.cos(elev) * 0.6) - @dodge) * (1 - Math.exp(-6.0 * dt))
    @heading = (desired + @dodge) % 360
    fx, fy = Geom.forward(@heading)
    # Distance au sol voulue, jamais derrière un mur (sinon on regarderait
    # l'intérieur d'un immeuble).
    want_back = free_distance(px, py, -fx, -fy, dist * Math.cos(elev))
    # Lissée : on se rapproche vite quand un mur arrive, on recule doucement
    # ensuite (sans à-coups).
    @chase_back ||= want_back
    rate = want_back < @chase_back ? 18.0 : 2.5
    @chase_back += (want_back - @chase_back) * (1 - Math.exp(-rate * dt))
    back = @chase_back
    # Un mur la rapproche : elle descend avec (même angle), mais garde un
    # minimum de hauteur pour voir le joueur par-dessus.
    height = [[back, 14.0].max * Math.tan(elev), dist * Math.sin(elev)].min
    @eye = [px - fx * back, py - fy * back, 4.0 + height]
    # vue plongeante : on regarde le joueur plutôt que loin devant
    ahead = set[:ahead] * (Math.cos(elev) / Math.cos(Geom.rad(base))).clamp(0.0, 1.0)
    # rapprochée par un mur : elle vise plus près (le joueur reste à l'écran)
    ahead *= (back / (dist * Math.cos(elev))).clamp(0.0, 1.0)
    @target = [px + fx * ahead, py + fy * ahead, 4.0]
    @x = px
    @y = py
  end

  # --------------------------------------------------------- ce qu'on voit

  # Le point (px, py) du sol est-il dans le champ de la caméra (à la marge près) ?
  # Sert à faire apparaître / disparaître piétons et voitures hors de vue.
  def sees?(px, py, margin = 24)
    fx, fy = Geom.forward(@heading)
    dx = px - @eye[0]
    dy = py - @eye[1]
    along = dx * fx + dy * fy
    return false if along < -margin || Math.hypot(dx, dy) > VIEW_DIST + margin

    side = (dx * -fy + dy * fx).abs
    half = Math.tan(FOV * Config::WIDTH / Config::HEIGHT / 2 * Math::PI / 180)
    side < along * half + margin + 30
  end

  # Les objets (qui répondent à x, y) dans le carré du monde que la caméra
  # peut voir, à la marge près.
  def nearby(list, margin)
    ex, ey, = @eye
    r = VIEW_DIST + margin
    list.select { |o| (o.x - ex).abs < r && (o.y - ey).abs < r }
  end

  # Axes de l'écran dans le monde, pour les images face à la caméra :
  # droite (au sol) et haut (incliné comme la caméra).
  def billboard_axes
    right = [*Geom.right(@heading), 0.0]
    f = Geom.normalize(Geom.sub(@target, @eye))
    up = Geom.cross(f, right)
    up = up.map(&:-@) if up[2].negative?
    [right, up]
  end

  private

  # Stick droit : on tourne la caméra (et on la monte / baisse) ; relâché un
  # moment, elle revient doucement derrière la voiture (à pied, elle reste).
  def update_orbit(dt, car, stick)
    sx, sy = stick
    # Retour progressif : plus rapide quand on roule vite, lent à l'arrêt
    # (on a le temps de regarder autour de soi).
    speed = car ? car.speed.abs : 0.0
    k = 1 - Math.exp(-ORBIT_BACK * (0.25 + 0.75 * [speed / 120.0, 1.0].min) * dt)

    # gauche / droite : tourner autour
    if sx.zero?
      @yaw_idle += dt
      @orbit -= @orbit * k if @yaw_idle > ORBIT_RETURN && car
    else
      @yaw_idle = 0.0
      @orbit = Gosu.angle_diff(0, @orbit + sx * ORBIT_SPEED * dt) # reste entre -180 et 180
    end
    # haut / bas : incliner (du ras du sol à la vue plongeante)
    if sy.zero?
      @pitch_idle += dt
      @pitch -= @pitch * k if @pitch_idle > ORBIT_RETURN && car
    else
      @pitch_idle = 0.0
      @pitch += sy * PITCH_SPEED * dt # stick vers le haut = caméra plus basse (borné par ELEVATION)
    end
  end

  # Décalage (degrés) à donner à la caméra pour avoir au moins "need" pixels
  # libres derrière elle : 0 si c'est déjà le cas, sinon le plus petit
  # décalage qui marche (en restant du même côté que le décalage actuel).
  def wall_dodge(px, py, heading, need)
    room = lambda do |h|
      fx, fy = Geom.forward(h)
      free_distance(px, py, -fx, -fy, need + 6)
    end
    return 0.0 if room.(heading) >= need

    DODGE_STEPS.sort_by { |off| (off - @dodge).abs }.find { |off| room.(heading + off) >= need } || @dodge
  end

  # Distance libre (sans bâtiment) depuis (x, y) dans la direction (dx, dy).
  def free_distance(x, y, dx, dy, max)
    d = 0.0
    d += 2 while d < max && !@map.building_at?(x + dx * (d + 2), y + dy * (d + 2))
    [d - 6, 3.0].max # de la marge devant le mur (jamais dedans, même collé au mur)
  end
end
