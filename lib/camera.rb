# Caméra "poursuite" (façon GTA 3) : derrière et au-dessus du joueur,
# tournée dans la direction heading, on voit l'horizon.
class Camera
  CHASE_FOV  = 60.0  # angle de vue vertical (degrés)
  VIEW_DIST  = 1100.0 # distance d'affichage (brouillard juste avant)

  attr_accessor :x, :y, :heading # (x, y) : le joueur suivi
  attr_accessor :eye, :target    # [x, y, z] de l'œil et du point visé

  # Taille des "gros pixels" (2 = image de 640 x 360, 3 = 427 x 240,
  # 4 = 320 x 180 très pixelisé). F6 les fait défiler.
  CHASE_PIXELS = [2.0, 3.0, 4.0].freeze
  attr_reader :chase_pixel

  def next_chase_pixel
    @chase_pixel = CHASE_PIXELS[(CHASE_PIXELS.index(@chase_pixel) + 1) % CHASE_PIXELS.size]
  end

  def initialize(x, y, heading = 0.0)
    @x = x.to_f
    @y = y.to_f
    @chase_pixel = CHASE_PIXELS.first
    @heading = heading.to_f
    @eye = [x, y, 40.0]
    @target = [x, y, 0.0]
  end

  # Carré du monde qui contient tout ce qu'on peut voir : [x0, y0, x1, y1].
  def visible_rect
    ex, ey, = @eye
    [ex - VIEW_DIST, ey - VIEW_DIST, ex + VIEW_DIST, ey + VIEW_DIST]
  end

  # Le point (x, y) du sol est-il dans le champ de la caméra (à la marge près) ?
  # Sert à faire apparaître / disparaître piétons et voitures hors de vue.
  def sees?(px, py, margin = 24)
    a = @heading * Math::PI / 180
    fx = Math.sin(a)
    fy = -Math.cos(a)
    dx = px - @eye[0]
    dy = py - @eye[1]
    along = dx * fx + dy * fy
    return false if along < -margin || Math.hypot(dx, dy) > VIEW_DIST + margin

    side = (dx * -fy + dy * fx).abs
    half = Math.tan(CHASE_FOV * Config::WIDTH / Config::HEIGHT / 2 * Math::PI / 180)
    side < along * half + margin + 30
  end
end
