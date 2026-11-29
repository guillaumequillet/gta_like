require "gosu"

# Manette (Xbox ou compatible), en plus du clavier.
#
# Boutons Gosu (manette type Xbox) : 0 = A, 1 = B, 2 = X, 3 = Y,
# 4 = View, 6 = Menu, 7 = clic stick gauche, 9 = LB, 10 = RB.
module Pad
  DEADZONE = 0.2 # en dessous, le stick est considéré au repos

  A      = Gosu::GP_BUTTON_0
  B      = Gosu::GP_BUTTON_1
  Y      = Gosu::GP_BUTTON_3
  VIEW   = Gosu::GP_BUTTON_4
  MENU   = Gosu::GP_BUTTON_6
  L3     = Gosu::GP_BUTTON_7
  LB     = Gosu::GP_BUTTON_9
  RB     = Gosu::GP_BUTTON_10

  module_function

  # Stick gauche : [x, y] de -1 à 1 (y vers le bas), 0 dans la zone morte.
  def left_stick
    x = Gosu.axis(Gosu::GP_LEFT_STICK_X_AXIS)
    y = Gosu.axis(Gosu::GP_LEFT_STICK_Y_AXIS)
    return [0.0, 0.0] if Math.hypot(x, y) < DEADZONE

    [x, y]
  end

  # Stick droit (caméra) : [x, y] de -1 à 1, 0 dans la zone morte.
  # Zone morte plus large : au repos, beaucoup de sticks "dérivent" un peu,
  # et la caméra ne reviendrait jamais derrière la voiture.
  CAMERA_DEADZONE = 0.3

  # Chaque axe est filtré séparément : une petite pression involontaire vers
  # le haut ne doit pas empêcher la caméra de revenir derrière la voiture.
  # Axe vertical : seule une poussée franche compte (au-delà de PITCH_PUSH).
  # Certaines manettes "dérivent" fortement sur cet axe au repos (ex. -0,78,
  # avec des variations) : ça ne fait pas bouger la caméra.
  PITCH_PUSH = 0.9

  def right_stick
    x = calibrated(Gosu::GP_RIGHT_STICK_X_AXIS)
    y = Gosu.axis(Gosu::GP_RIGHT_STICK_Y_AXIS)
    [x.abs < CAMERA_DEADZONE ? 0.0 : x, y.abs < PITCH_PUSH ? 0.0 : y]
  end

  # Étalonnage automatique : certaines manettes renvoient au repos une valeur
  # loin de 0 (ex. -0,78). Si un axe reste immobile sur la même valeur plus
  # de STILL_TIME secondes, cette valeur devient son "zéro" - sauf près de la
  # butée (stick tenu à fond, pas une dérive).
  STILL_TIME = 4.0
  STILL_EPS = 0.02
  HELD = 0.9 # au-delà, c'est forcément quelqu'un qui pousse le stick

  def calibrated(axis)
    @axes ||= Hash.new { |h, k| h[k] = { rest: 0.0, last: 0.0, since: Gosu.milliseconds } }
    a = @axes[axis]
    v = Gosu.axis(axis)
    now = Gosu.milliseconds
    if (v - a[:last]).abs > STILL_EPS
      a[:last] = v
      a[:since] = now
    elsif now - a[:since] > STILL_TIME * 1000 && v.abs < HELD
      a[:rest] = v # immobile depuis longtemps : c'est la position de repos
    end
    v - a[:rest]
  end

  # Valeurs brutes et zéros étalonnés (affichage de debug).
  def right_stick_raw = [Gosu.axis(Gosu::GP_RIGHT_STICK_X_AXIS), Gosu.axis(Gosu::GP_RIGHT_STICK_Y_AXIS)]
  def right_stick_rest = [Gosu::GP_RIGHT_STICK_X_AXIS, Gosu::GP_RIGHT_STICK_Y_AXIS].map { |a| @axes&.dig(a, :rest) || 0.0 }

  # Gâchettes : 0 (relâchée) à 1 (enfoncée).
  def right_trigger = trigger(Gosu::GP_RIGHT_TRIGGER_AXIS)
  def left_trigger = trigger(Gosu::GP_LEFT_TRIGGER_AXIS)

  def trigger(axis)
    v = Gosu.axis(axis)
    v < 0.05 ? 0.0 : v
  end

  def down?(*buttons) = buttons.any? { |b| Gosu.button_down?(b) }
end
