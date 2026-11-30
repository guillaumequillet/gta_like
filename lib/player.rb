require_relative "textures"
require_relative "walker"

# Le personnage contrôlé par le joueur, à pied.
class Player
  include Walker

  WALK_SPEED = 55.0  # pixels monde / seconde
  RUN_SPEED  = 105.0 # en courant
  TURN_SPEED = 720.0 # degrés / seconde
  STEP_LEN   = 9.0   # distance parcourue par image d'animation
  RADIUS     = 4     # demi-largeur de la "boîte" de collision
  # coins + milieux des côtés + centre (pour ne pas passer à travers un poteau)
  PROBES = [-RADIUS, 0, RADIUS].product([-RADIUS, 0, RADIUS]).freeze

  attr_reader :x, :y, :angle, :speed
  attr_reader :sheet # planche du personnage debout (8 vues x 3 poses)

  def initialize(x, y)
    @x = x.to_f
    @y = y.to_f
    @angle = 180.0 # regarde vers le bas au départ
    @speed = 0.0
    @walk_dist = 0.0
    @sheet = Textures.person_sheet(Textures::PLAYER_LOOK)
  end

  def images = @sheet.values
  def moving? = !@speed.zero?

  # Téléporte le joueur (sortie de voiture...).
  def place(x, y, angle = @angle)
    @x = x.to_f
    @y = y.to_f
    @angle = angle.to_f
    @speed = 0.0
  end

  # Le joueur tiendrait-il à cet endroit ? (world : répond à solid_at?)
  def fits?(world, x, y) = !blocked?(world, x, y)

  # (dx, dy) : direction voulue dans le monde (pas forcément unitaire).
  def update(dt, dx, dy, running, world)
    if dx.zero? && dy.zero?
      @speed = 0.0
      @walk_dist = 0.0 # revient en position "debout"
      return
    end

    len = Math.sqrt(dx * dx + dy * dy)
    @speed = running ? RUN_SPEED : WALK_SPEED
    # Un axe après l'autre : si un seul est bloqué, on glisse le long du mur.
    # Si on est déjà coincé (une voiture poussée sur nous), on se dégage librement.
    stuck = blocked?(world, @x, @y)
    nx = @x + dx / len * @speed * dt
    @x = nx if stuck || !blocked?(world, nx, @y)
    ny = @y + dy / len * @speed * dt
    @y = ny if stuck || !blocked?(world, @x, ny)

    turn_towards(Gosu.angle(0, 0, dx, dy), dt)
    @walk_dist += @speed * dt
  end

  private

  def blocked?(world, x, y)
    PROBES.any? { |ox, oy| world.solid_at?(x + ox, y + oy) }
  end
end
