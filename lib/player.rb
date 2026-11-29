require_relative "textures"

# Le personnage contrôlé par le joueur, à pied.
class Player
  WALK_SPEED = 55.0  # pixels monde / seconde
  RUN_SPEED  = 105.0 # avec Maj
  TURN_SPEED = 720.0 # degrés / seconde
  STEP_LEN   = 7.0   # distance parcourue par image d'animation

  # Cycle de marche : jambes au milieu, gauche devant, milieu, droite devant.
  CYCLE = [0, 1, 0, -1].freeze

  attr_reader :x, :y, :angle, :speed

  def initialize(x, y)
    @x = x.to_f
    @y = y.to_f
    @angle = 180.0 # regarde vers le bas au départ
    @speed = 0.0
    @walk_dist = 0.0
    @frames = { -1 => Textures.character(Textures::PLAYER_LOOK, -1),
                0 => Textures.character(Textures::PLAYER_LOOK, 0),
                1 => Textures.character(Textures::PLAYER_LOOK, 1) }
    @shadow = Textures.shadow
    @sheet = Textures.person_sheet(Textures::PLAYER_LOOK) # debout (vue poursuite)
  end

  # Images du joueur (pour l'atlas OpenGL) et image du moment.
  attr_reader :sheet

  def images = @frames.values + [@shadow] + @sheet.values

  def stride = @speed.zero? ? 0 : CYCLE[(@walk_dist / STEP_LEN).floor % CYCLE.size]

  def sprite
    @frames[@speed.zero? ? 0 : CYCLE[(@walk_dist / STEP_LEN).floor % CYCLE.size]]
  end

  # Téléporte le joueur (sortie de voiture...).
  def place(x, y, angle = @angle)
    @x = x.to_f
    @y = y.to_f
    @angle = angle.to_f
    @speed = 0.0
  end

  # Le joueur tiendrait-il à cet endroit ?
  def fits?(world, x, y) = !blocked?(world, x, y)

  # dx, dy : direction voulue (-1, 0 ou 1 chacun).
  # map : tout objet qui répond à solid_at?(x, y).
  def update(dt, dx, dy, running, map)
    if dx.zero? && dy.zero?
      @speed = 0.0
      @walk_dist = 0.0 # revient en position "debout"
      return
    end

    len = Math.sqrt(dx * dx + dy * dy)
    @speed = running ? RUN_SPEED : WALK_SPEED
    # Un axe après l'autre : si un seul est bloqué, on glisse le long du mur.
    # Si on est déjà coincé (une voiture poussée sur nous), on se dégage librement.
    stuck = blocked?(map, @x, @y)
    nx = @x + dx / len * @speed * dt
    @x = nx if stuck || !blocked?(map, nx, @y)
    ny = @y + dy / len * @speed * dt
    @y = ny if stuck || !blocked?(map, @x, ny)

    turn_towards(Gosu.angle(0, 0, dx, dy), dt)
    @walk_dist += @speed * dt
  end

  private

  RADIUS = 4 # demi-largeur de la "boîte" de collision
  # coins + milieux des côtés + centre (pour ne pas passer à travers un poteau)
  PROBES = [-RADIUS, 0, RADIUS].product([-RADIUS, 0, RADIUS]).freeze

  def blocked?(map, x, y)
    PROBES.any? { |ox, oy| map.solid_at?(x + ox, y + oy) }
  end

  # Rotation progressive vers l'angle cible, par le plus court chemin.
  def turn_towards(target, dt)
    diff = Gosu.angle_diff(@angle, target)
    max = TURN_SPEED * dt
    @angle = (@angle + diff.clamp(-max, max)) % 360
  end
end
