# Cycle jour / nuit : l'heure avance, et donne la lumière ambiante, la teinte
# du ciel et le niveau de "nuit" (qui allume lampadaires, phares, fenêtres).
class DayCycle
  DAY_LENGTH = 4 * 60.0 # secondes réelles pour 24 heures de jeu (1 h = 10 s)

  # Repères de la journée : [heure, lumière ambiante (r, g, b), teinte du ciel, nuit 0..1]
  KEYS = [
    [0.0,  [0.20, 0.23, 0.40], [0.10, 0.13, 0.30], 1.0], # nuit
    [5.0,  [0.20, 0.23, 0.40], [0.10, 0.13, 0.30], 1.0],
    [6.5,  [0.95, 0.70, 0.55], [1.00, 0.70, 0.55], 0.4], # aube
    [8.0,  [1.00, 1.00, 1.00], [1.00, 1.00, 1.00], 0.0], # jour
    [17.5, [1.00, 1.00, 1.00], [1.00, 1.00, 1.00], 0.0],
    [19.0, [1.00, 0.66, 0.46], [1.00, 0.62, 0.45], 0.3], # crépuscule
    [20.5, [0.20, 0.23, 0.40], [0.10, 0.13, 0.30], 1.0], # nuit
    [24.0, [0.20, 0.23, 0.40], [0.10, 0.13, 0.30], 1.0]
  ].freeze

  attr_reader :hour # 0 .. 24

  def initialize(hour = 10.0)
    @hour = hour
  end

  def update(dt)
    @hour = (@hour + dt * 24 / DAY_LENGTH) % 24
  end

  # Avance d'une heure (touche F7, pour tester).
  def skip(hours = 1.0)
    @hour = (@hour + hours) % 24
  end

  def ambient = blend(1)
  def sky_tint = blend(2)
  def night = blend(3)

  # "14:05"
  def clock
    format("%02d:%02d", @hour.floor, ((@hour % 1) * 60).floor)
  end

  private

  # Valeur interpolée entre les deux repères qui encadrent l'heure actuelle.
  def blend(index)
    a, b = KEYS.each_cons(2).find { |k0, k1| @hour >= k0[0] && @hour <= k1[0] }
    t = (@hour - a[0]) / (b[0] - a[0])
    t = t * t * (3 - 2 * t) # transition douce
    va = a[index]
    vb = b[index]
    return va + (vb - va) * t if va.is_a?(Numeric)

    va.zip(vb).map { |x, y| x + (y - x) * t }
  end
end
