require "gosu"
require_relative "config"
require_relative "geom"
require_relative "tilemap"
require_relative "buildings"
require_relative "scenery"
require_relative "camera"
require_relative "player"
require_relative "car"
require_relative "car_collisions"
require_relative "skid_marks"
require_relative "pedestrians"
require_relative "traffic"
require_relative "audio"
require_relative "input"
require_relative "day_cycle"
require_relative "particles"
require_relative "mission"
require_relative "hud"
require_relative "screen_capture"
require_relative "gl/gl_world"

# La fenêtre du jeu : crée la ville et ses habitants, fait avancer le monde
# à chaque image, puis le dessine (OpenGL) avec l'interface par-dessus (Gosu).
class Game < Gosu::Window
  include ScreenCapture

  BLAST_RADIUS = 70.0 # portée du souffle d'une explosion
  WRECK_STAY   = 25.0 # secondes avant qu'une carcasse hors de vue disparaisse
  ENTER_MARGIN = 12   # distance max à la carrosserie pour monter
  ENTER_SPEED  = 40   # au-delà, la voiture roule trop vite pour monter dedans

  # (lus par l'interface et les scripts de test)
  attr_reader :camera, :map, :player, :cars, :driving, :traffic, :crowd, :mission, :day, :money

  def initialize
    super(Config::WIDTH, Config::HEIGHT)
    self.caption = Config::TITLE

    city = City.new(Config::BLOCKS_X, Config::BLOCKS_Y)
    @scenery = Scenery.new(city)
    @map = Tilemap.new(city, @scenery)
    t = Config::TILE
    # Départ : sur le trottoir gauche d'un pâté proche du centre.
    start_tx, start_ty = city.block_origin(Config::BLOCKS_X / 2, Config::BLOCKS_Y / 2)
    start_ty += City::BLOCK / 2
    @player = Player.new(start_tx * t + t / 2, start_ty * t + t / 2)
    @cars = parked_cars(start_tx, start_ty)
    # voitures garées sur le parking du supermarché
    city.parking.each_with_index do |(x, y, angle), i|
      @cars << Car.new(x, y, angle, Textures::CAR_COLORS[(i * 3 + 1) % Textures::CAR_COLORS.size])
    end
    @driving = nil # la voiture conduite, ou nil à pied
    @skids = SkidMarks.new
    @crowd = Crowd.new(city, @scenery)
    @particles = Particles.new
    @traffic = Traffic.new(city, @scenery, @cars)
    @traffic.on_remove { |car| @skids.forget(car) }
    @mission = Mission.new(city)
    @mission.start(@cars, @traffic, @player)
    @gl_world = GLWorld.new(city: city, tilemap: @map, buildings: Buildings.new(city), scenery: @scenery,
                            crowd: @crowd, player: @player, particles: @particles, mission: @mission)
    @camera = Camera.new(@map, @player.x, @player.y, @player.angle)
    @hud = Hud.new(city)
    @audio = Audio.new
    @day = DayCycle.new(10.0) # la partie commence à 10 h
    @money = 0
    @last_ms = Gosu.milliseconds
  end

  # Obstacles pour le joueur à pied : bâtiments, mobilier et voitures.
  def solid_at?(x, y)
    @map.solid_at?(x, y) || @cars.any? { |c| c.contains?(x, y) }
  end

  # La voiture où l'on peut monter (assez proche, à l'arrêt, intacte), ou nil.
  def car_to_enter
    car = @cars.min_by { |c| Gosu.distance(c.x, c.y, @player.x, @player.y) }
    return nil unless car&.contains?(@player.x, @player.y, ENTER_MARGIN)

    car
  end

  # ---------------------------------------------------------------- image

  def update
    save_capture
    now = Gosu.milliseconds
    dt = [(now - @last_ms) / 1000.0, 0.05].min # plafonné si la fenêtre a gelé
    @last_ms = now
    @scenery.update(dt)
    @day.update(dt)

    @scenery.smash(@cars, dt) # poteaux arrachés avant que les voitures ne bougent
    drive_cars(dt)
    car_hits = CarCollisions.resolve_all(@cars, @map)
    @cars.each { |car| @skids.track(car) }
    update_damage(dt, car_hits)

    if @driving
      @player.place(@driving.x, @driving.y, @driving.angle)
    else
      dx, dy = @camera.to_world(*Controls.move) # par rapport à l'écran
      @player.update(dt, dx, dy, Controls.run?, self)
    end
    @crowd.update(dt, @player, @cars, @map, @driving.nil?, @camera)
    play_sounds(dt, car_hits)
    update_mission(dt)
    @camera.update(dt, @player.x, @player.y, @driving, Controls.camera_stick)
  end

  def draw
    @gl_world.draw(@camera, @cars, @skids, @driving.nil?, @day)
    @hud.draw(self)
    capture_frame
  end

  def button_down(id)
    case Controls::ACTIONS[id]
    when :quit        then close
    when :car_door    then @driving ? exit_car : enter_car
    when :minimap     then @hud.show_minimap = !@hud.show_minimap
    when :new_mission then @mission.start(@cars, @traffic, @player)
    when :debug       then @hud.debug = !@hud.debug
    when :resolution  then @camera.next_pixel_size
    when :next_hour   then @day.skip(1.0)
    when :screenshot  then screenshot
    when :mute
      @audio.muted = !@audio.muted
      @audio.stop_loops if @audio.muted
    else super
    end
  end

  private

  def listener = [@player.x, @player.y]

  # La voiture du joueur suit les commandes ; celles du trafic sont
  # conduites par Traffic ; les autres (garées, abandonnées) roulent en roue
  # libre jusqu'à l'arrêt.
  def drive_cars(dt)
    @throttle = Controls.throttle
    steer, = Controls.move
    @cars.each do |car|
      if car.equal?(@driving)
        car.update(dt, @map, throttle: @throttle, steer: steer, handbrake: Controls.handbrake?)
      elsif !@traffic.driver_of(car)
        car.update(dt, @map)
      end
    end
    @traffic.update(dt, @map, @player, @crowd.peds, @camera, @driving)
  end

  # ------------------------------------------------------------- voitures

  def enter_car
    car = car_to_enter
    return if car.nil? || car.speed.abs > ENTER_SPEED || car.burning? || car.wrecked?

    @traffic.release(car) # le conducteur s'en va
    @driving = car
    @camera.snap_behind(car.angle)
    @audio.play_at(:door_open, car.x, car.y, listener)
    @audio.play_later(0.35, :door_close, car.x, car.y)
  end

  # On sort côté conducteur (gauche), sinon à droite, sinon derrière / devant.
  # force : éjecté (explosion), même s'il n'y a pas de place.
  def exit_car(force: false)
    car = @driving
    side  = car.width / 2 + 8
    front = car.length / 2 + 8
    spot = [[-side, 0], [side, 0], [0, -front], [0, front]].map { |s, f| car.to_world(s, f) }
                                                          .find { |x, y| @player.fits?(self, x, y) }
    spot ||= car.to_world(-side, 0) if force
    return unless spot # coincé : on reste dans la voiture

    @driving = nil
    @player.place(*spot, car.angle)
    @camera.keep_direction
    @audio.play_at(:door_open, car.x, car.y, listener)
    @audio.play_later(0.4, :door_close, car.x, car.y)
  end

  # Chocs -> dégâts, feu, explosions, fumée ; carcasses retirées hors de vue.
  def update_damage(dt, car_hits)
    car_hits.each do |_, _, j, a, b|
      dmg = [j - 25.0, 0.0].max * 0.15
      a.damage(dmg / a.mass)
      b.damage(dmg / b.mass)
    end
    @cars.each { |c| c.damage([c.impact - 70.0, 0.0].max * 0.12) } # contre un mur
    @cars.each do |c|
      @traffic.release(c) if c.burning? && @traffic.driver_of(c) # le chauffeur s'enfuit
      explode(c) if c.update_fire(dt)
    end
    @particles.car_effects(@cars, dt)
    @particles.update(dt)
    gone = @cars.select do |c|
      c.wrecked? && c.wreck_t > WRECK_STAY && !c.equal?(@driving) && !@camera.sees?(c.x, c.y, 60)
    end
    gone.each { |c| @skids.forget(c) }
    @cars.reject! { |c| gone.include?(c) }
  end

  # Explosion : boule de feu, souffle qui pousse et abîme les voitures
  # proches (réaction en chaîne possible), piétons renversés.
  def explode(car)
    @particles.explosion(car.x, car.y)
    @audio.play_at(:explosion, car.x, car.y, listener, 1.0)
    exit_car(force: true) if car.equal?(@driving)
    car.spin += rand(-120.0..120.0)
    @cars.each do |o|
      next if o.equal?(car)

      dx = o.x - car.x
      dy = o.y - car.y
      d = Math.hypot(dx, dy)
      next if d > BLAST_RADIUS || d < 0.1

      f = 1 - d / BLAST_RADIUS
      o.vx += dx / d * 260 * f / o.mass
      o.vy += dy / d * 260 * f / o.mass
      o.spin += rand(-200.0..200.0) * f
      o.damage(60 * f)
    end
    @crowd.peds.each do |p|
      next if p.down?

      dx = p.x - car.x
      dy = p.y - car.y
      d = Math.hypot(dx, dy)
      p.knock_down(dx / [d, 1].max * 160, dy / [d, 1].max * 160) if d < 45
    end
  end

  # Deux voitures garées de chaque côté du pâté de départ, et une
  # camionnette sur la voie descendante devant le joueur.
  def parked_cars(start_tx, start_ty)
    t = Config::TILE
    road_x = (start_tx - City::ROAD / 2) * t # milieu de la route à gauche du trottoir
    lane = City::ROAD * t / 4                # décalage d'une voie par rapport au milieu
    colors = Textures::CAR_COLORS
    [
      Car.new(road_x + lane, start_ty * t, 0, colors[0]), # voie montante
      Car.new(road_x + lane, (start_ty + 3) * t, 0, colors[1]),
      Car.new((start_tx + City::BLOCK) * t + lane, start_ty * t, 180, colors[2]), # voie descendante
      Car.new(road_x - lane, (start_ty - 2) * t, 180, Textures::VAN_COLORS[0], :van)
    ]
  end

  # ---------------------------------------------------------- son, mission

  # Boucles (moteur, crissement, klaxon) et sons ponctuels de l'image.
  def play_sounds(dt, car_hits)
    @audio.update(dt, listener, @driving, @driving && @throttle > 0.1, @driving && Controls.horn?, @cars)
    @audio.play_crashes(dt, car_hits, @cars, listener)
    @cars.each { |c| c.impact = 0.0 } # choc contre un mur : lu par les dégâts et le son
    @crowd.hits.each { |x, y, _| @audio.play_at(:thud, x, y, listener, 0.9) }
    @scenery.broken.each { |x, y| @audio.play_at(:crash_light, x, y, listener, 0.8) }
    @traffic.honks.each { |x, y| @audio.play_at(:horn_short, x, y, listener, 0.7) }
  end

  def update_mission(dt)
    @mission.update(dt, @driving).each do |event|
      case event
      when :delivered
        @money += Mission::REWARD
        @hud.show_banner("MISSION RÉUSSIE", "+#{Mission::REWARD} $", Gosu::Color.rgb(255, 210, 40))
        @audio.play_at(:mission_pass, *listener, listener)
      when :failed
        @hud.show_banner("MISSION ÉCHOUÉE", "le véhicule est détruit", Gosu::Color.rgb(230, 60, 50))
        @audio.play_at(:mission_fail, *listener, listener)
      when :restart
        @mission.start(@cars, @traffic, @player)
      end
    end
    @hud.update(dt)
  end
end
