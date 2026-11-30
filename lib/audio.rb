require "gosu"
require "fileutils"
require_relative "synth"

# Gestion du son : charge (ou génère) les sons, gère les boucles continues
# (moteur, crissement, klaxon) et joue les sons ponctuels "dans l'espace"
# (volume selon la distance, gauche/droite selon la position).
#
# Un fichier assets/sounds/<nom>.wav ou .ogg remplace le son généré.
class Audio
  ROOT      = File.expand_path("..", __dir__)
  ASSETS    = File.join(ROOT, "assets", "sounds")
  CACHE     = File.join(ROOT, "cache", "sounds")
  VERSION   = 5 # à incrémenter pour régénérer les sons après une modif de Synth

  MASTER    = 0.8
  ENGINE_VOLUME = 0.3 # moteur volontairement discret (en attendant de vrais enregistrements)
  HEARING   = 650.0 # distance (px monde) au-delà de laquelle on n'entend plus
  PAN_RANGE = 350.0
  CRASH_GAP = 0.08 # délai minimal entre deux sons de choc (s)

  # Boîte de vitesses fictive (px/s) : le régime remonte à chaque rapport.
  GEARS = [0, 50, 100, 155, 210, 275].freeze

  attr_accessor :muted

  def initialize
    @samples = load_all
    @engine = nil # boucles du moteur en cours de lecture (une par régime)
    @screech = nil
    @horn = nil
    @rpm = 0.2
    @muted = false
    @delayed = [] # [délai restant, nom, x, y, volume]
    @crash_cd = 0.0
  end

  # À chaque image.
  #   listener : [x, y] position de l'écoute (le joueur)
  #   car      : voiture conduite (ou nil), throttle : gaz enfoncé ?
  def update(dt, listener, car, throttle, horn_held, cars)
    update_engine(dt, car, throttle)
    update_screech(listener, cars)
    update_horn(car && horn_held)

    @delayed.each { |d| d[0] -= dt }
    @delayed.select { |d| d[0] <= 0 }.each { |_, name, x, y, vol| play_at(name, x, y, listener, vol) }
    @delayed.reject! { |d| d[0] <= 0 }
  end

  # Son ponctuel placé dans le monde.
  def play_at(name, x, y, listener, volume = 1.0)
    return if @muted

    dist = Gosu.distance(x, y, *listener)
    att = 1.0 - dist / HEARING
    return if att <= 0

    pan = ((x - listener[0]) / PAN_RANGE).clamp(-1.0, 1.0)
    @samples[name].play_pan(pan, (volume * att * att * MASTER).clamp(0.0, 1.0))
  end

  def play_later(delay, name, x, y, volume = 1.0)
    @delayed << [delay, name, x, y, volume]
  end

  # Le choc le plus fort de l'image : entre voitures (hits : [[x, y, force]])
  # ou contre un mur (vitesse d'impact de chaque voiture).
  def play_crashes(dt, hits, cars, listener)
    @crash_cd -= dt
    crashes = hits.map { |x, y, j| [x, y, j / 80.0] }
    cars.each { |c| crashes << [c.x, c.y, c.impact / 200.0] if c.impact > 40 }
    x, y, force = crashes.max_by(&:last)
    return unless force && force > 0.1 && @crash_cd <= 0

    play_at(force > 0.55 ? :crash : :crash_light, x, y, listener, force.clamp(0.3, 1.0))
    @crash_cd = CRASH_GAP
  end

  # Coupe toutes les boucles (ex. : sourdine).
  def stop_loops
    @engine&.each(&:stop)
    [@screech, @horn].compact.each(&:stop)
    @engine = @screech = @horn = nil
  end

  private

  # ------------------------------------------------------------- boucles

  def loop_channel(name)
    @samples[name].play(0.0, 1.0, true) # démarre en silence, réglé ensuite
  end

  # Toutes les boucles du moteur tournent en même temps ; on n'entend que
  # les deux plus proches du régime actuel (fondu de l'une à l'autre), et
  # chacune n'est accélérée / ralentie que légèrement.
  #
  # Ton propre assets/sounds/engine.wav : une seule boucle, accélérée.
  def update_engine(dt, car, throttle)
    unless car && !@muted
      @engine&.each(&:stop)
      @engine = nil
      return
    end

    v = car.speed.abs
    gear = GEARS.each_cons(2).find_index { |_lo, hi| v < hi } || GEARS.size - 2
    lo = GEARS[gear]
    hi = GEARS[gear + 1]
    frac = ((v - lo) / (hi - lo)).clamp(0.0, 1.0)
    target = gear.zero? ? 0.2 + 0.8 * frac : 0.35 + 0.65 * frac
    target = [target, 0.45].max if throttle && v < 10 # on "fait ronfler" à l'arrêt
    @rpm += (target - @rpm) * [dt * 10, 1.0].min      # le régime suit avec un peu d'inertie
    volume = (0.3 + (throttle ? 0.2 : 0.0) + @rpm * 0.1) * MASTER * ENGINE_VOLUME

    if @samples[:engine] # son personnalisé
      @engine ||= [loop_channel(:engine)]
      @engine[0].speed = 0.7 + @rpm * 1.4
      @engine[0].volume = volume
      return
    end

    freqs = Synth::ENGINE_FREQS
    @engine ||= freqs.each_index.map { |i| loop_channel(:"engine_#{i}") }
    fire = 18 + @rpm * 170 # explosions / s voulues (~52 au ralenti, ~190 à fond)
    i = (freqs.each_cons(2).find_index { |_a, b| fire < b } || freqs.size - 2)
    t = ((fire - freqs[i]) / (freqs[i + 1] - freqs[i]).to_f).clamp(0.0, 1.0)
    @engine.each_with_index do |ch, k|
      w = if k == i then Math.cos(t * Math::PI / 2)
          elsif k == i + 1 then Math.sin(t * Math::PI / 2)
          else 0.0
          end
      ch.volume = volume * w
      ch.speed = fire / freqs[k] if w.positive?
    end
  end

  # Le crissement le plus fort parmi les voitures proches qui glissent.
  def update_screech(listener, cars)
    best = 0.0
    pan = 0.0
    unless @muted
      cars.each do |c|
        next unless c.rear_skid || c.front_skid

        dist = Gosu.distance(c.x, c.y, *listener)
        next if dist > HEARING

        slip = Math.hypot(c.vx, c.vy) / 180.0
        loud = slip.clamp(0.0, 1.0) * (1 - dist / HEARING)**2
        next unless loud > best

        best = loud
        pan = ((c.x - listener[0]) / PAN_RANGE).clamp(-1.0, 1.0)
      end
    end

    if best < 0.02
      @screech&.volume = 0.0
      return
    end
    @screech ||= loop_channel(:screech)
    @screech.volume = best * 0.2 * MASTER # crissement discret
    @screech.pan = pan
  end

  def update_horn(held)
    if held && !@muted
      @horn ||= @samples[:horn].play(0.6 * MASTER, 1.0, true)
    else
      @horn&.stop
      @horn = nil
    end
  end

  # ---------------------------------------------------------- chargement

  def load_all
    FileUtils.mkdir_p(CACHE)
    samples = Synth.all.to_h do |name, make|
      path = custom_file(name) || File.join(CACHE, "#{name}_v#{VERSION}.wav")
      Synth.write_wav(path, make.call) unless File.exist?(path)
      [name, Gosu::Sample.new(path)]
    end
    engine = custom_file(:engine) # remplace les boucles de moteur générées
    samples[:engine] = Gosu::Sample.new(engine) if engine
    samples
  end

  # assets/sounds/<nom>.wav ou .ogg, s'il existe.
  def custom_file(name)
    %w[wav ogg].map { |ext| File.join(ASSETS, "#{name}.#{ext}") }.find { |f| File.exist?(f) }
  end
end
