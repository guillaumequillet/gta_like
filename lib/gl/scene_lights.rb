require_relative "gl_util"

# Lumières d'une image : ambiance de l'heure, brouillard, et la nuit les
# lampadaires et phares les plus proches de la caméra (les shaders n'en
# traitent qu'un nombre limité). apply(prog) les envoie à un programme.
class SceneLights
  # couleur du brouillard = celle de l'horizon du ciel (le sol s'y fond)
  SKY = Textures::SKY_HORIZON.map { |v| v / 255.0 }.freeze
  FOG_START = 0.8   # le brouillard commence à 80 % de la distance d'affichage
  NEAR_CUT = 6.0    # on ne dessine pas ce qui est à moins de 6 px de l'œil (voiture qui frôle la caméra)

  # On prend toutes les lumières dont la lueur peut se voir à l'écran (jusqu'à
  # la distance d'affichage), pas seulement les plus proches : sinon elles
  # s'allument au fur et à mesure qu'on avance. (= tailles des tableaux des shaders)
  MAX_LAMPS = 128
  MAX_SPOTS = 32
  LAMP_RADIUS = 62.0  # portée de la lumière d'un lampadaire
  HEAD_RANGE = 120.0  # portée des phares
  HEAD_CONE = 0.82    # cosinus du demi-angle du faisceau des phares

  attr_reader :fog_color, :sky_tint, :night

  def initialize(scenery)
    @street_lamps = scenery.items.select { |it| it.is_a?(Scenery::Lamp) }
    @fixed = scenery.glow_points # lumières fixes (auvent de la station)
  end

  def update(camera, cars, day)
    @eye = camera.eye
    @night = day.night
    @ambient = day.ambient
    @sky_tint = day.sky_tint
    @fog_color = SKY.zip(@sky_tint).map { |a, b| a * b }
    @lamps = []
    @spot_pos = []
    @spot_dir = []
    return if @night <= 0.01

    # voitures en feu : elles éclairent autour d'elles
    cars.select(&:burning?).first(4).each { |c| @lamps.push(c.x, c.y, 12.0, 70.0) }
    @fixed.each { |x, y, z, r| @lamps.push(x, y, z, r) if camera.sees?(x, y, r) }
    add_street_lamps(camera)
    add_headlights(camera, cars)
  end

  # Envoie les lumières au programme (déjà actif). near : distance de découpe
  # près de l'œil.
  def apply(prog, near: NEAR_CUT)
    prog.float("u_eye", *@eye)
    prog.float("u_fog", Camera::VIEW_DIST * FOG_START, Camera::VIEW_DIST)
    prog.float("u_fog_color", *@fog_color)
    prog.float("u_near", near)
    prog.float("u_ambient", *@ambient)
    prog.float("u_night", @night)
    prog.int("u_lamp_count", @lamps.size / 4)
    prog.vec4s("u_lamps", @lamps)
    prog.int("u_spot_count", @spot_pos.size / 4)
    prog.vec4s("u_spot_pos", @spot_pos)
    prog.vec4s("u_spot_dir", @spot_dir)
  end

  private

  def add_street_lamps(camera)
    visible = @street_lamps.reject(&:fallen).filter_map do |l|
      hx = l.x + l.dx * Scenery::ARM_LEN
      hy = l.y + l.dy * Scenery::ARM_LEN
      [Math.hypot(hx - camera.x, hy - camera.y), hx, hy] if camera.sees?(hx, hy, LAMP_RADIUS)
    end
    visible.sort_by!(&:first) # au-delà du maximum, on garde les plus proches
    visible.first(MAX_LAMPS - @lamps.size / 4).each { |_, hx, hy| @lamps.push(hx, hy, Scenery::POLE_H - 4, LAMP_RADIUS) }
  end

  # Phares : un cône devant chaque voiture, un peu incliné vers le sol.
  def add_headlights(camera, cars)
    lit = cars.filter_map do |c|
      [Math.hypot(c.x - camera.x, c.y - camera.y), c] if !c.wrecked? && camera.sees?(c.x, c.y, HEAD_RANGE)
    end
    lit.sort_by!(&:first)
    lit.first(MAX_SPOTS).each do |_, c|
      fx, fy = c.forward
      @spot_pos.push(c.x + fx * c.length / 2, c.y + fy * c.length / 2, 6.0, HEAD_RANGE)
      n = Math.sqrt(fx * fx + fy * fy + 0.12**2)
      @spot_dir.push(fx / n, fy / n, -0.12 / n, HEAD_CONE)
    end
  end
end
