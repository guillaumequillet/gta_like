require "gosu"
require_relative "config"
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
require_relative "minimap"
require_relative "audio"
require_relative "gl/gl_world"
require_relative "input"
require_relative "day_cycle"
require_relative "particles"
require_relative "mission"
require_relative "gps"
require_relative "compass"

class Game < Gosu::Window
  # Gosu utilise la position physique des touches :
  # KB_W/A/S/D correspondent à Z/Q/S/D sur un clavier AZERTY.
  KEYS_UP    = [Gosu::KB_W, Gosu::KB_UP, Gosu::GP_DPAD_UP].freeze
  KEYS_DOWN  = [Gosu::KB_S, Gosu::KB_DOWN, Gosu::GP_DPAD_DOWN].freeze
  KEYS_LEFT  = [Gosu::KB_A, Gosu::KB_LEFT, Gosu::GP_DPAD_LEFT].freeze
  KEYS_RIGHT = [Gosu::KB_D, Gosu::KB_RIGHT, Gosu::GP_DPAD_RIGHT].freeze
  KEYS_RUN   = [Gosu::KB_LEFT_SHIFT, Gosu::KB_RIGHT_SHIFT].freeze
  KEY_ENTER_CAR = Gosu::KB_E
  KEY_HANDBRAKE = Gosu::KB_SPACE
  KEY_MINIMAP   = Gosu::KB_TAB # (KB_M serait la touche "," sur un clavier AZERTY)
  KEY_HORN      = Gosu::KB_H   # même place en AZERTY et QWERTY
  KEY_MUTE      = Gosu::KB_F4
  KEY_RESOLUTION = Gosu::KB_F6 # finesse de l'image
  KEY_TIME       = Gosu::KB_F7 # avance l'heure d'une heure (pour tester le jour / la nuit)
  KEY_MISSION    = Gosu::KB_F2 # nouvelle mission de livraison

  # Vue poursuite (façon GTA 3) : distance derrière, hauteur, point visé devant.
  CHASE_CAR  = { back: 58.0, up: 30.0, ahead: 40.0, follow: 3.5 }.freeze
  CHASE_FOOT = { back: 52.0, up: 26.0, ahead: 22.0, follow: 5.0 }.freeze # personnage chibi, plus petit
  # Stick droit : tourner la caméra autour du joueur / de la voiture.
  ORBIT_SPEED  = 160.0 # degrés/s, stick à fond
  ORBIT_RETURN = 0.4   # secondes sans toucher le stick avant le retour derrière
  ORBIT_BACK   = 3.0   # vitesse du retour (plus grand = plus rapide)
  PITCH_SPEED  = 70.0  # degrés/s : le stick droit (haut / bas) incline la caméra
  ELEVATION    = (5.0..80.0) # angle de la caméra au-dessus de l'horizon : du ras du sol à la vue plongeante
  FOOT_ELEVATION_MAX = 38.0 # à pied, pas trop plongeante : les personnages sont des images plates

  CRASH_GAP     = 0.08 # délai minimal entre deux sons de choc (s)
  BLAST_RADIUS  = 70.0 # portée du souffle d'une explosion
  WRECK_STAY    = 25.0 # secondes avant qu'une carcasse hors de vue disparaisse

  ENTER_MARGIN  = 12   # distance max à la carrosserie pour monter
  KMH_PER_PX    = 0.6  # conversion px/s -> km/h pour l'affichage

  attr_reader :camera, :map, :player, :cars, :driving

  def initialize
    super(Config::WIDTH, Config::HEIGHT)
    self.caption = Config::TITLE

    city = City.new(Config::BLOCKS_X, Config::BLOCKS_Y)
    @scenery = Scenery.new(city)
    @map = Tilemap.new(city, scenery: @scenery)
    @buildings = Buildings.new(city)
    t = Config::TILE
    # Départ : sur le trottoir gauche d'un bloc proche du centre.
    start_tx = (Config::BLOCKS_X / 2) * City::PERIOD + City::ROAD
    start_ty = (Config::BLOCKS_Y / 2) * City::PERIOD + City::ROAD + City::BLOCK / 2
    @player = Player.new(start_tx * t + t / 2, start_ty * t + t / 2)
    @cars = spawn_parked_cars(start_tx, start_ty)
    @driving = nil # la voiture conduite, ou nil à pied
    @skids = SkidMarks.new
    @crowd = Crowd.new(city, @scenery)
    # tout le monde du jeu est dessiné en OpenGL ; Gosu ne fait plus que l'interface
    @gl_world = GLWorld.new(city, @map, @buildings, @scenery, @crowd, @player)
    @particles = Particles.new
    @gl_world.particles = @particles
    @traffic = Traffic.new(city, @scenery, @cars)
    @traffic.on_remove { |car| @skids.forget(car) }

    @camera = Camera.new(@player.x, @player.y, @player.angle)
    @follow = @player.angle # la caméra part de derrière le joueur
    @font = Gosu::Font.new(18)
    @big_font = Gosu::Font.new(32)
    @minimap = Minimap.new(city, @font)
    @compass = Compass.new(@font)
    @show_minimap = true
    @audio = Audio.new
    @day = DayCycle.new(10.0) # la partie commence à 10 h
    @money = 0
    @mission = Mission.new(city)
    @gps = Gps.new
    @gl_world.mission = @mission
    @mission.start(@cars, @traffic, @player)
    @banner = nil # [texte, sous-texte, couleur, temps restant]
    @crash_cd = 0.0
    @debug = true
    @last_ms = Gosu.milliseconds
  end

  # Obstacles pour le joueur à pied : bâtiments + voitures.
  def solid_at?(x, y)
    @map.solid_at?(x, y) || @cars.any? { |c| c.contains?(x, y) }
  end

  def update
    save_screenshot if @shot_pixels
    now = Gosu.milliseconds
    dt = [(now - @last_ms) / 1000.0, 0.05].min # plafonné si la fenêtre a gelé
    @last_ms = now
    @scenery.update(dt)
    @day.update(dt)

    # Clavier / croix directionnelle, sinon stick gauche de la manette.
    dx = axis(KEYS_LEFT, KEYS_RIGHT)
    dy = axis(KEYS_UP, KEYS_DOWN)
    keyboard_dy = dy
    sx, sy = Pad.left_stick
    dx = sx if dx.zero?
    dy = sy if dy.zero?
    # En voiture : gâchettes (droite = gaz, gauche = frein / arrière), sinon Z / S.
    pad_throttle = Pad.right_trigger - Pad.left_trigger
    @throttle = keyboard_dy.zero? ? pad_throttle : -keyboard_dy

    @scenery.smash(@cars, dt) # poteaux arrachés avant que les voitures ne bougent
    @cars.each do |car|
      if car.equal?(@driving)
        car.update(dt, @map, throttle: @throttle, steer: dx,
                             handbrake: Gosu.button_down?(KEY_HANDBRAKE) || Pad.down?(Pad::RB, Pad::B))
      elsif !@traffic.driver_of(car)
        car.update(dt, @map) # garée ou abandonnée : roue libre jusqu'à l'arrêt
      end
    end
    @traffic.update(dt, @map, @player, @crowd.peds, @camera, @driving)
    car_hits = CarCollisions.resolve_all(@cars, @map)
    @cars.each { |car| @skids.track(car) }
    update_damage(dt, car_hits)

    if @driving
      @player.place(@driving.x, @driving.y, @driving.angle)
    else
      walk_on_foot(dt, dx, dy)
    end
    @crowd.update(dt, @player, @cars, @map, @driving.nil?, @camera)
    play_sounds(dt, car_hits)
    update_mission(dt)

    update_camera(dt)
  end

  def draw
    draw_scene
    draw_hud
    draw_debug if @debug
    read_screenshot if @shot_request
  end

  # Le monde seul (séparé pour pouvoir le capturer en image).
  def draw_scene
    @gl_world.draw(@camera, @cars, @skids, @driving.nil?, @day)
  end

  def button_down(id)
    case id
    when Gosu::KB_ESCAPE  then close
    when Gosu::KB_F3      then @debug = !@debug
    when Gosu::KB_F12     then screenshot
    when KEY_ENTER_CAR, Pad::Y then @driving ? exit_car : enter_car
    when KEY_MINIMAP, Pad::MENU then @show_minimap = !@show_minimap
    when KEY_RESOLUTION         then @camera.next_chase_pixel
    when KEY_TIME               then @day.skip(1.0)
    when KEY_MISSION            then @mission.start(@cars, @traffic, @player)
    when KEY_MUTE
      @audio.muted = !@audio.muted
      @audio.stop_loops if @audio.muted
    else super
    end
  end

  # Capture d'écran : l'image est lue à la fin du prochain dessin (OpenGL ne
  # peut pas servir dans Gosu.render), puis enregistrée à l'image suivante.
  def screenshot(path = nil)
    Dir.mkdir("screenshots") unless Dir.exist?("screenshots")
    path ||= "screenshots/shot_#{Time.now.strftime('%Y%m%d_%H%M%S')}.png"
    @shot_request = path
  end

  # Une capture est-elle en attente ? (utile aux scripts de test)
  def screenshot_pending? = !@shot_request.nil? || !@shot_pixels.nil?

  def nearest_car
    @cars.min_by { |c| Gosu.distance(c.x, c.y, @player.x, @player.y) }
  end

  def enter_car
    car = nearest_car
    return unless car && car.contains?(@player.x, @player.y, ENTER_MARGIN)
    return if car.speed.abs > 40 # trop rapide pour monter dedans
    return if car.burning? || car.wrecked?

    @traffic.release(car) # le conducteur s'en va
    @driving = car
    @follow = car.angle # la caméra poursuite se place d'emblée derrière la voiture
    @orbit = 0.0
    @audio.play_at(:door_open, car.x, car.y, listener)
    @audio.play_later(0.35, :door_close, car.x, car.y)
  end

  # On sort côté conducteur (gauche), sinon à droite, sinon derrière / devant.
  # force : éjecté (explosion), même s'il n'y a pas de place.
  def exit_car(force: false)
    car = @driving
    side  = car.width / 2 + 8
    front = car.length / 2 + 8
    spots = [[-side, 0], [side, 0], [0, -front], [0, front]]
    spot = spots.map { |side, front| car.to_world(side, front) }
                .find { |x, y| @player.fits?(self, x, y) }
    spot ||= car.to_world(-side, 0) if force
    return unless spot # coincé : on reste dans la voiture

    @driving = nil
    @player.place(*spot, car.angle)
    @follow = @camera.heading # à pied, la caméra garde son orientation
    @orbit = 0.0
    @audio.play_at(:door_open, car.x, car.y, listener)
    @audio.play_later(0.4, :door_close, car.x, car.y)
  end

  private

  def listener = [@player.x, @player.y]

  # ------------------------------------------------------------ mission

  def update_mission(dt)
    @mission.update(dt, @driving).each do |event|
      case event
      when :delivered
        @money += Mission::REWARD
        @banner = ["MISSION RÉUSSIE", "+#{Mission::REWARD} $", Gosu::Color.rgb(255, 210, 40), 4.0]
        @audio.play_at(:mission_pass, *listener, listener)
      when :failed
        @banner = ["MISSION ÉCHOUÉE", "le véhicule est détruit", Gosu::Color.rgb(230, 60, 50), 4.0]
        @audio.play_at(:mission_fail, *listener, listener)
      when :restart
        @mission.start(@cars, @traffic, @player)
      end
    end
    @banner[3] -= dt if @banner
    @banner = nil if @banner && @banner[3] <= 0
  end

  # Itinéraire jusqu'à l'objectif de la mission (affiché sur la minimap).
  def gps_route
    to = @mission.target
    to && @gps.route(@player.x, @player.y, *to)
  end

  # Boussole en haut : direction de la caméra, et celle de l'objectif.
  def draw_compass
    eye = @camera.eye
    look = @camera.target
    heading = Gosu.angle(eye[0], eye[1], look[0], look[1])
    to = @mission.target
    marks = to ? [[Gosu.angle(@player.x, @player.y, *to), @mission.state == :fetch ? :car : :flag]] : []
    @compass.draw(heading, marks)
  end

  def draw_mission
    text = @mission.objective
    # tout en bas : la voiture, en vue poursuite, occupe le bas du centre
    if text
      if (route = gps_route) # distance restante, par les rues
        meters = (route.each_cons(2).sum { |a, b| Gosu.distance(*a, *b) } / Config::TILE * 2).round # case = 2 m
        text = "#{text}  -  #{meters} m"
      end
      shadowed(@font, text, (Config::WIDTH - @font.text_width(text)) / 2, Config::HEIGHT - 32)
    end
    money = "#{@money} $"
    shadowed(@big_font, money, Config::WIDTH - 20 - @big_font.text_width(money), 52)
    return unless @banner

    title, sub, color, = @banner
    x = (Config::WIDTH - @big_font.text_width(title) * 1.5) / 2
    @big_font.draw_text(title, x + 3, Config::HEIGHT / 3 + 3, 10, 1.5, 1.5, Gosu::Color::BLACK)
    @big_font.draw_text(title, x, Config::HEIGHT / 3, 10, 1.5, 1.5, color)
    shadowed(@big_font, sub, (Config::WIDTH - @big_font.text_width(sub)) / 2, Config::HEIGHT / 3 + 56)
  end

  # ------------------------------------------------------------ dégâts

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

  def walk_on_foot(dt, dx, dy)
    running = KEYS_RUN.any? { |k| Gosu.button_down?(k) } || Pad.down?(Pad::A)
    # Par rapport à la caméra : haut = s'éloigner d'elle, gauche = gauche de
    # l'écran. Le personnage se tourne tout seul dans le sens de la marche.
    a = @camera.heading * Math::PI / 180
    fx = Math.sin(a) # devant la caméra
    fy = -Math.cos(a)
    rx = Math.cos(a) # droite de l'écran
    ry = Math.sin(a)
    @player.update(dt, rx * dx - fx * dy, ry * dx - fy * dy, running, self)
  end

  DODGE_STEPS = (1..6).flat_map { |i| [i * 15.0, -i * 15.0] }.freeze # jusqu'à 90° de chaque côté

  # Décalage (degrés) à donner à la caméra pour avoir au moins "need" pixels
  # libres derrière elle : 0 si c'est déjà le cas, sinon le plus petit
  # décalage qui marche (en restant du même côté que le décalage actuel).
  def wall_dodge(px, py, heading, need)
    room = lambda do |h|
      a = h * Math::PI / 180
      free_distance(px, py, -Math.sin(a), Math.cos(a), need + 6)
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

  # Caméra derrière et au-dessus, tournée doucement dans le sens de la
  # voiture (ou du personnage) ; un peu plus loin quand on va vite.
  def update_camera(dt)
    set = @driving ? CHASE_CAR : CHASE_FOOT
    @follow ||= @camera.heading
    # En voiture, la caméra se replace derrière elle. À pied, elle reste où
    # on l'a mise (stick droit) : on se déplace par rapport à elle.
    if @driving
      diff = Gosu.angle_diff(@follow, @driving.angle)
      @follow = (@follow + diff * (1 - Math.exp(-set[:follow] * dt))) % 360
    end
    update_orbit(dt)
    speed = @driving ? Math.hypot(@driving.vx, @driving.vy) : 0.0
    px = @player.x
    py = @player.y
    # La caméra est sur un arc de cercle autour du joueur : distance fixe,
    # angle au-dessus de l'horizon réglable au stick droit (haut / bas).
    base = Math.atan2(set[:up], set[:back]) * 180 / Math::PI
    # butée haute : à pied, limitée (en descendant de voiture, la caméra s'y
    # ramène en douceur au lieu de sauter)
    top = @driving ? ELEVATION.max : FOOT_ELEVATION_MAX
    @elev_max ||= top
    @elev_max += (top - @elev_max) * (1 - Math.exp(-4.0 * dt))
    @pitch = @pitch.clamp(ELEVATION.min - base, [@elev_max - base, ELEVATION.min - base].max) # pas de zone morte aux butées
    elev = (base + @pitch) * Math::PI / 180
    dist = Math.hypot(set[:up], set[:back]) + speed * 0.08
    # Mur juste derrière : la caméra pivote vers le côté libre le plus
    # proche (comme dans GTA) plutôt que de se coller au joueur.
    desired = (@follow + @orbit) % 360
    @dodge ||= 0.0
    @dodge += (wall_dodge(px, py, desired, dist * Math.cos(elev) * 0.6) - @dodge) * (1 - Math.exp(-6.0 * dt))
    @camera.heading = (desired + @dodge) % 360
    a = @camera.heading * Math::PI / 180
    fx = Math.sin(a)
    fy = -Math.cos(a)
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
    @camera.eye = [px - fx * back, py - fy * back, 4.0 + height]
    # vue plongeante : on regarde le joueur plutôt que loin devant
    ahead = set[:ahead] * (Math.cos(elev) / Math.cos(base * Math::PI / 180)).clamp(0.0, 1.0)
    # rapprochée par un mur : elle vise plus près (le joueur reste à l'écran)
    ahead *= (back / (dist * Math.cos(elev))).clamp(0.0, 1.0)
    @camera.target = [px + fx * ahead, py + fy * ahead, 4.0]
    @camera.x = px
    @camera.y = py
  end

  # Stick droit : on tourne la caméra (et on la monte / baisse) ; relâché un
  # moment, elle revient doucement derrière la voiture / le personnage.
  def update_orbit(dt)
    @orbit ||= 0.0
    @pitch ||= 0.0
    @yaw_idle ||= 0.0
    @pitch_idle ||= 0.0
    sx, sy = Pad.right_stick
    # Retour progressif : plus rapide quand on roule vite, lent à l'arrêt
    # (on a le temps de regarder autour de soi).
    speed = @driving ? @driving.speed.abs : 0.0
    k = 1 - Math.exp(-ORBIT_BACK * (0.25 + 0.75 * [speed / 120.0, 1.0].min) * dt)

    # gauche / droite : tourner autour ; relâché -> retour derrière la voiture
    # (à pied, la caméra reste où on l'a tournée)
    if sx.zero?
      @yaw_idle += dt
      @orbit -= @orbit * k if @yaw_idle > ORBIT_RETURN && @driving
    else
      @yaw_idle = 0.0
      @orbit = Gosu.angle_diff(0, @orbit + sx * ORBIT_SPEED * dt) # reste entre -180 et 180
    end
    # haut / bas : incliner (du ras du sol à la vue plongeante) ; relâché ->
    # angle normal en voiture (à pied, la caméra reste où on l'a mise)
    if sy.zero?
      @pitch_idle += dt
      @pitch -= @pitch * k if @pitch_idle > ORBIT_RETURN && @driving
    else
      @pitch_idle = 0.0
      @pitch += sy * PITCH_SPEED * dt # stick vers le haut = caméra plus basse (borné par ELEVATION)
    end
  end

  # Lit l'image affichée (après tous les dessins : z très élevé).
  def read_screenshot
    path = @shot_request
    @shot_request = nil
    Gosu.gl(1_000_000) do
      vp = GLUtil.get_int(OpenGL::GL_VIEWPORT)
      w = vp[2]
      h = vp[3]
      buf = "\0".b * (w * h * 4)
      GLUtil.glPixelStorei(OpenGL::GL_PACK_ALIGNMENT, 1)
      GLUtil.glReadPixels(0, 0, w, h, OpenGL::GL_RGBA, OpenGL::GL_UNSIGNED_BYTE, buf)
      @shot_pixels = [path, w, h, buf]
    end
  end

  # OpenGL lit l'image de bas en haut : on remet les lignes dans l'ordre.
  ShotImage = Struct.new(:columns, :rows, :to_blob)

  def save_screenshot
    path, w, h, buf = @shot_pixels
    @shot_pixels = nil
    flipped = (0...h).map { |y| buf.byteslice((h - 1 - y) * w * 4, w * 4) }.join
    Gosu::Image.new(ShotImage.new(w, h, flipped)).save(path)
  end

  # Sons de l'image : boucles (moteur, crissement, klaxon) + événements.
  def play_sounds(dt, car_hits)
    horn = Gosu.button_down?(KEY_HORN) || Pad.down?(Pad::LB, Pad::L3)
    @audio.update(dt, listener, @driving, @driving && @throttle > 0.1, @driving && horn, @cars)

    @crash_cd -= dt
    # chocs entre voitures (force = impulsion) et contre les murs (vitesse)
    crashes = car_hits.map { |x, y, j| [x, y, j / 80.0] }
    @cars.each do |c|
      crashes << [c.x, c.y, c.impact / 200.0] if c.impact > 40
      c.impact = 0.0
    end
    loudest = crashes.max_by(&:last)
    if loudest && loudest[2] > 0.1 && @crash_cd <= 0
      x, y, force = loudest
      @audio.play_at(force > 0.55 ? :crash : :crash_light, x, y, listener, force.clamp(0.3, 1.0))
      @crash_cd = CRASH_GAP
    end

    @crowd.hits.each { |x, y, _| @audio.play_at(:thud, x, y, listener, 0.9) }
    @scenery.broken.each { |x, y| @audio.play_at(:crash_light, x, y, listener, 0.8) }
    @traffic.honks.each { |x, y| @audio.play_at(:horn_short, x, y, listener, 0.7) }
  end

  def spawn_parked_cars(start_tx, start_ty)
    t = Config::TILE
    road_x = (start_tx - City::ROAD / 2) * t # milieu de la route à gauche du trottoir
    lane = City::ROAD * t / 4                # décalage d'une voie par rapport au milieu
    colors = Textures::CAR_COLORS
    [
      # garées au milieu du pâté, loin des carrefours
      Car.new(road_x + lane, start_ty * t, 0, colors[0]),        # voie montante
      Car.new(road_x + lane, (start_ty + 3) * t, 0, colors[1]),
      # de l'autre côté du pâté, voie descendante
      Car.new((start_tx + City::BLOCK) * t + lane, start_ty * t, 180, colors[2]),
      # une camionnette, sur la voie descendante devant le joueur
      Car.new(road_x - lane, (start_ty - 2) * t, 180, Textures::VAN_COLORS[0], :van)
    ]
  end

  def axis(negative, positive)
    (positive.any? { |k| Gosu.button_down?(k) } ? 1 : 0) -
      (negative.any? { |k| Gosu.button_down?(k) } ? 1 : 0)
  end

  def draw_hud
    # l'heure, en haut à droite
    shadowed(@big_font, @day.clock, Config::WIDTH - 20 - @big_font.text_width(@day.clock), 12)
    if @show_minimap
      @minimap.draw(@player.x, @player.y, @driving ? @driving.angle : @player.angle,
                    @cars, @traffic, @driving, @mission.target, gps_route)
    end
    draw_mission
    draw_compass
    if @driving
      text = "#{(@driving.speed.abs * KMH_PER_PX).round} km/h"
      shadowed(@big_font, text, Config::WIDTH - 20 - @big_font.text_width(text), Config::HEIGHT - 50)
      draw_damage_bar(@driving)
    elsif (car = nearest_car) && car.contains?(@player.x, @player.y, ENTER_MARGIN)
      text = "E : monter dans la voiture"
      shadowed(@font, text, (Config::WIDTH - @font.text_width(text)) / 2, Config::HEIGHT - 60)
    end
  end

  def draw_debug
    lines = [
      "FPS #{Gosu.fps}   piétons #{@crowd.peds.size}   renversés #{@crowd.knocked}   voitures #{@cars.size} (IA #{@traffic.drivers.size})",
      "Joueur #{@player.x.round}, #{@player.y.round}  angle #{@player.angle.round}   "       "stick droit #{Pad.right_stick_raw.map { |v| v.round(2) }.inspect} (zéro #{Pad.right_stick_rest.map { |v| v.round(2) }.inspect})  caméra tournée #{(@orbit || 0).round}°",
      "A pied : ZQSD marcher, Maj courir, E monter",
      "En voiture : Z gaz, S frein/arrière, Q/D tourner, Espace frein à main, H klaxon, E descendre",
      "F6 : résolution   F7 : +1 heure   F2 : nouvelle mission   Tab : minimap   F3 : debug   F4 : son   F12 : capture   Echap : quitter",
      "Manette : stick gauche, stick droit caméra, A courir, Y monter/descendre, RT/LT gaz/frein, RB frein à main, LB klaxon"
    ]
    lines.each_with_index { |text, i| shadowed(@font, text, 10, 52 + i * 22) } # (sous la boussole)
  end

  # État du véhicule : barre au-dessus de la vitesse (verte -> rouge), et
  # alerte quand il brûle.
  def draw_damage_bar(car)
    w = 160
    x = Config::WIDTH - 20 - w
    y = Config::HEIGHT - 66
    r = car.health_ratio
    Gosu.draw_rect(x - 2, y - 2, w + 4, 12, Gosu::Color::BLACK, 10)
    Gosu.draw_rect(x, y, w, 8, Gosu::Color.rgb(60, 20, 20), 10)
    color = Gosu::Color.rgb((255 * (1 - r)).round.clamp(60, 255), (200 * r).round.clamp(40, 200), 40)
    Gosu.draw_rect(x, y, (w * r).round, 8, color, 10)
    return unless car.burning?

    text = "Le véhicule brûle : sors vite !"
    shadowed(@font, text, (Config::WIDTH - @font.text_width(text)) / 2, Config::HEIGHT - 90)
  end

  def shadowed(font, text, x, y)
    font.draw_text(text, x + 2, y + 2, 10, 1, 1, Gosu::Color::BLACK)
    font.draw_text(text, x, y, 10, 1, 1, Gosu::Color::WHITE)
  end
end
