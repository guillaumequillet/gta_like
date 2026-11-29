require_relative "textures"

# Fumée et flammes : petites images pixel art face à la caméra, qui montent,
# grossissent (fumée) ou rétrécissent (flammes), puis disparaissent.
class Particles
  MAX = 700
  # kind : :smoke (grise), :dark (noire), :fire
  P = Struct.new(:x, :y, :z, :vx, :vy, :vz, :age, :life, :kind, :size)

  # Images : une par sorte de fumée, trois pour les flammes (jaune -> rouge).
  def self.images
    @images ||= {
      smoke: Textures.puff([150, 150, 150], 1),
      dark: Textures.puff([52, 50, 50], 2),
      fire: [Textures.puff([255, 236, 120], 3), Textures.puff([250, 200, 40], 4), Textures.puff([255, 70, 20], 5)]
    }
  end

  def self.all_images = images.values.flatten

  attr_reader :list

  def initialize
    @list = []
    @rng = Random.new(7)
    @acc = Hash.new(0.0) # émissions en attente (fractions), par [voiture, sorte]
  end

  def update(dt)
    @list.each do |p|
      p.age += dt
      p.x += p.vx * dt
      p.y += p.vy * dt
      p.z += p.vz * dt
      drag = Math.exp(-1.5 * dt)
      p.vx *= drag
      p.vy *= drag
    end
    @list.reject! { |p| p.age >= p.life }
  end

  # Fumée / flammes des voitures abîmées, au-dessus du moteur (à l'avant).
  def car_effects(cars, dt)
    @acc.keep_if { |(car, _), _| cars.include?(car) }
    cars.each do |car|
      next if car.wrecked? && car.wreck_t > 6 # la carcasse finit de fumer

      x, y = car.to_world(0, car.length / 2.0 - 7)
      if car.wrecked?
        x = car.x
        y = car.y
        emit_rate(car, :dark, 10, dt) { emit(:dark, x, y, 10, spread: 6, up: 16, size: 7, life: 1.8) }
      elsif car.burning?
        emit_rate(car, :fire, 28, dt) { emit(:fire, x, y, 9, spread: 4, up: 22, size: 6, life: 0.55) }
        emit_rate(car, :dark, 10, dt) { emit(:dark, x, y, 14, spread: 4, up: 18, size: 6, life: 1.6) }
      elsif car.health_ratio < 0.3
        emit_rate(car, :dark, 9, dt) { emit(:dark, x, y, 9, spread: 3, up: 16, size: 5, life: 1.4) }
      elsif car.health_ratio < 0.6
        emit_rate(car, :smoke, 5, dt) { emit(:smoke, x, y, 9, spread: 3, up: 14, size: 4, life: 1.2) }
      end
    end
  end

  # Explosion : boule de feu puis gros nuage noir.
  def explosion(x, y)
    40.times do
      a = @rng.rand(2 * Math::PI)
      v = @rng.rand(20.0..90.0)
      add(:fire, x, y, @rng.rand(2.0..12.0), Math.cos(a) * v, Math.sin(a) * v, @rng.rand(10.0..50.0),
          @rng.rand(0.4..0.9), @rng.rand(7.0..12.0))
    end
    30.times do
      a = @rng.rand(2 * Math::PI)
      v = @rng.rand(10.0..50.0)
      add(:dark, x, y, @rng.rand(4.0..16.0), Math.cos(a) * v, Math.sin(a) * v, @rng.rand(12.0..30.0),
          @rng.rand(1.5..3.0), @rng.rand(8.0..14.0))
    end
  end

  # Image et taille d'une particule à son âge actuel.
  def look(p)
    f = p.age / p.life
    if p.kind == :fire
      [Particles.images[:fire][[(f * 3).floor, 2].min], p.size * (1.0 - 0.5 * f)]
    else
      [Particles.images[p.kind], p.size * (1.0 + 1.5 * f)]
    end
  end

  private

  def emit_rate(car, kind, per_second, dt)
    key = [car, kind]
    @acc[key] += per_second * dt
    while @acc[key] >= 1
      @acc[key] -= 1
      yield
    end
  end

  def emit(kind, x, y, z, spread:, up:, size:, life:)
    add(kind, x + @rng.rand(-spread..spread) * 0.5, y + @rng.rand(-spread..spread) * 0.5, z,
        @rng.rand(-spread..spread), @rng.rand(-spread..spread), up * @rng.rand(0.8..1.2),
        life * @rng.rand(0.8..1.2), size * @rng.rand(0.8..1.2))
  end

  def add(kind, x, y, z, vx, vy, vz, life, size)
    return if @list.size >= MAX

    @list << P.new(x, y, z, vx, vy, vz, 0.0, life, kind, size)
  end
end
