# Caméra, en deux modes :
#   :top   - vue de dessus (GTA 1/2) : (x, y) = point du monde au centre de
#            l'écran, zoom = pixels d'écran par pixel du monde.
#   :chase - vue "poursuite" (GTA 3) : derrière et au-dessus du joueur,
#            tournée dans la direction heading, on voit l'horizon.
class Camera
  CHASE_FOV  = 60.0  # angle de vue vertical (degrés)
  VIEW_DIST  = 1100.0 # distance d'affichage en vue poursuite (brouillard juste avant)

  attr_accessor :x, :y, :zoom, :mode, :heading
  attr_accessor :eye, :target # vue poursuite : [x, y, z] de l'œil et du point visé

  # Vue poursuite : taille des "gros pixels" (2 = image de 640 x 360,
  # 3 = 427 x 240, 4 = 320 x 180 très pixelisé). F6 les fait défiler.
  CHASE_PIXELS = [2.0, 3.0, 4.0].freeze
  attr_reader :chase_pixel

  def next_chase_pixel
    @chase_pixel = CHASE_PIXELS[(CHASE_PIXELS.index(@chase_pixel) + 1) % CHASE_PIXELS.size]
  end

  def initialize(x, y, zoom)
    @x = x.to_f
    @y = y.to_f
    @zoom = zoom.to_f
    @mode = :top
    @chase_pixel = CHASE_PIXELS.first
    @heading = 0.0
    @eye = [x, y, 40.0]
    @target = [x, y, 0.0]
  end

  def chase? = @mode == :chase

  # Hauteur de la caméra au-dessus du sol (perspective de la vue de dessus).
  # Dézoomer = monter plus haut = perspective plus douce.
  def height = Config::CAMERA_HEIGHT * Math.sqrt(Config::PIXEL_SCALE / @zoom)

  # Empêche de voir au-delà des bords de la carte (vue de dessus).
  def clamp_to(world_w, world_h)
    half_w = Config::WIDTH / 2.0 / @zoom
    half_h = Config::HEIGHT / 2.0 / @zoom
    @x = @x.clamp(half_w, [world_w - half_w, half_w].max)
    @y = @y.clamp(half_h, [world_h - half_h, half_h].max)
  end

  # Rectangle du monde qui contient tout ce qu'on peut voir : [x0, y0, x1, y1].
  def visible_rect
    if chase?
      ex, ey, = @eye
      return [ex - VIEW_DIST, ey - VIEW_DIST, ex + VIEW_DIST, ey + VIEW_DIST]
    end

    half_w = Config::WIDTH / 2.0 / @zoom
    half_h = Config::HEIGHT / 2.0 / @zoom
    [@x - half_w, @y - half_h, @x + half_w, @y + half_h]
  end

  # Le point (x, y) du sol est-il visible à l'écran (à la marge près) ?
  # Sert à faire apparaître / disparaître piétons et voitures hors de vue.
  def sees?(px, py, margin = 24)
    unless chase?
      x0, y0, x1, y1 = visible_rect
      return px > x0 - margin && px < x1 + margin && py > y0 - margin && py < y1 + margin
    end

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

  # Position calée sur un pixel entier du monde : sert au rendu basse
  # résolution (OpenGL), qui compense ensuite l'écart à l'agrandissement.
  def snapped = [@x.round, @y.round]

  # Position à l'écran de l'origine du monde (arrondie au pixel).
  def screen_origin
    [(Config::WIDTH / 2.0 - @x * @zoom).round, (Config::HEIGHT / 2.0 - @y * @zoom).round]
  end
end
