require_relative "config"
require_relative "city"
require_relative "car"
require_relative "textures"

# Mission de livraison : aller chercher un véhicule garé quelque part en
# ville, puis l'amener et l'arrêter dans une zone de livraison.
#   :fetch   -> aller jusqu'au véhicule et monter dedans
#   :deliver -> le conduire jusqu'à la zone, s'y arrêter
#   :success / :failed -> message, puis nouvelle mission (ou F2)
class Mission
  REWARD    = 500
  HOLD      = 1.0  # secondes à l'arrêt dans la zone pour valider
  STOP_SPEED = 8.0 # vitesse (px/s) considérée comme "à l'arrêt"
  END_DELAY = 6.0  # secondes de message avant la mission suivante
  MIN_TRIP  = 700  # distance minimale véhicule -> zone (px monde)
  ZONE_LEN  = 80.0 # longueur de la zone, le long de la voie

  # Zone : rectangle aligné sur les axes (centre, demi-largeur, demi-hauteur).
  Zone = Struct.new(:x, :y, :hw, :hh) do
    def contains?(px, py) = (px - x).abs <= hw && (py - y).abs <= hh
  end

  attr_reader :state, :car, :zone, :hold

  def initialize(city, seed: 4242)
    @city = city
    @rng = Random.new(seed)
    @state = nil
  end

  # Nouvelle mission : un véhicule garé loin du joueur, une zone loin du véhicule.
  def start(cars, traffic, player)
    finish_cleanup(traffic)
    spots = parking_spots
    far = spots.select { |x, y, _| Gosu.distance(x, y, player.x, player.y).between?(350, 900) }
    x, y, angle = (far.empty? ? spots : far).sample(random: @rng)
    @car = Car.new(x, y, angle, Textures::CAR_COLORS.sample(random: @rng))
    cars << @car
    traffic.keep(@car) # ne disparaît pas quand on s'éloigne
    zx, zy, = spots.select { |sx, sy, _| Gosu.distance(sx, sy, x, y) > MIN_TRIP }.sample(random: @rng)
    lane = City::ROAD * Config::TILE / 2.0 # largeur d'une voie
    @zone = Zone.new(zx, zy, lane / 2, ZONE_LEN / 2)
    @state = :fetch
    @hold = 0.0
    @end_t = 0.0
    @events = []
  end

  # Avance la mission ; renvoie les événements (:delivered, :failed, :restart).
  def update(dt, driving)
    @events = []
    case @state
    when :fetch
      return fail_with if @car.wrecked?

      @state = :deliver if driving.equal?(@car)
    when :deliver
      return fail_with if @car.wrecked?
      return @state = :fetch unless driving.equal?(@car) # descendu en route

      if parked_in_zone?
        @hold += dt
        succeed if @hold >= HOLD
      else
        @hold = 0.0
      end
    when :success, :failed
      @end_t += dt
      @events << :restart if @end_t >= END_DELAY
    end
    @events
  end

  def active? = %i[fetch deliver].include?(@state)

  # Où aller : le véhicule, puis la zone (pour la flèche et la minimap).
  def target
    case @state
    when :fetch then [@car.x, @car.y]
    when :deliver then [@zone.x, @zone.y]
    end
  end

  def objective
    case @state
    when :fetch then "Récupère la voiture (flèche jaune)"
    when :deliver
      @hold.positive? ? "Ne bouge plus..." : "Amène-la dans la zone jaune et arrête-toi dedans"
    when :success then "Livraison effectuée !"
    when :failed then "Le véhicule est détruit"
    end
  end

  # La voiture entière dans la zone (ses 4 coins), presque à l'arrêt.
  def parked_in_zone?
    return false if @car.speed.abs > STOP_SPEED

    hw = @car.width / 2.0
    hl = @car.length / 2.0
    [[-hw, -hl], [hw, -hl], [hw, hl], [-hw, hl]].all? { |a, b| @zone.contains?(*@car.to_world(a, b)) }
  end

  private

  def succeed
    @state = :success
    @end_t = 0.0
    @events << :delivered
  end

  def fail_with
    @state = :failed
    @end_t = 0.0
    @events << :failed
    @events
  end

  def finish_cleanup(traffic)
    traffic.unkeep(@car) if @car
  end

  # Places le long des routes verticales, au milieu de chaque tronçon entre
  # deux carrefours, voie de droite dans les deux sens : [x, y, angle].
  def parking_spots
    t = Config::TILE
    lane = City::ROAD * t / 4.0
    spots = []
    (0..Config::BLOCKS_X).each do |bx|
      cx = (bx * City::PERIOD + City::ROAD / 2.0) * t
      Config::BLOCKS_Y.times do |by|
        y = (by * City::PERIOD + City::ROAD + City::BLOCK / 2.0) * t
        spots << [cx + lane, y, 0]   # voie montante
        spots << [cx - lane, y, 180] # voie descendante
      end
    end
    spots
  end
end
