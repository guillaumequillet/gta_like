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

# Les commandes du jeu : clavier (AZERTY) et manette.
# Gosu utilise la position physique des touches : KB_W/A/S/D correspondent
# à Z/Q/S/D sur un clavier AZERTY.
module Controls
  UP    = [Gosu::KB_W, Gosu::KB_UP, Gosu::GP_DPAD_UP].freeze
  DOWN  = [Gosu::KB_S, Gosu::KB_DOWN, Gosu::GP_DPAD_DOWN].freeze
  LEFT  = [Gosu::KB_A, Gosu::KB_LEFT, Gosu::GP_DPAD_LEFT].freeze
  RIGHT = [Gosu::KB_D, Gosu::KB_RIGHT, Gosu::GP_DPAD_RIGHT].freeze

  # Touches ponctuelles -> action (voir Game#button_down).
  # (KB_M serait la touche "," en AZERTY : on préfère Tab, H, E, F...)
  ACTIONS = {
    Gosu::KB_ESCAPE => :quit,
    Gosu::KB_E => :car_door, Pad::Y => :car_door,
    Gosu::KB_TAB => :minimap, Pad::MENU => :minimap,
    Gosu::KB_F2 => :new_mission,
    Gosu::KB_F3 => :debug,
    Gosu::KB_F4 => :mute,
    Gosu::KB_F6 => :resolution,  # finesse de l'image
    Gosu::KB_F7 => :next_hour,   # pour tester le jour / la nuit
    Gosu::KB_F12 => :screenshot
  }.freeze

  module_function

  def held?(keys) = keys.any? { |k| Gosu.button_down?(k) }

  # Direction voulue [dx, dy] (-1..1) : clavier / croix, sinon stick gauche.
  def move
    sx, sy = Pad.left_stick
    dx = arrows_x
    dy = arrows_y
    [dx.zero? ? sx : dx, dy.zero? ? sy : dy]
  end

  # En voiture : 1 = gaz, -1 = frein / marche arrière. Z / S, sinon les
  # gâchettes (droite = gaz, gauche = frein), dosables.
  def throttle
    dy = arrows_y
    dy.zero? ? Pad.right_trigger - Pad.left_trigger : -dy
  end

  def handbrake? = Gosu.button_down?(Gosu::KB_SPACE) || Pad.down?(Pad::RB, Pad::B)
  def run? = held?([Gosu::KB_LEFT_SHIFT, Gosu::KB_RIGHT_SHIFT]) || Pad.down?(Pad::A)
  def horn? = Gosu.button_down?(Gosu::KB_H) || Pad.down?(Pad::LB, Pad::L3)

  # Stick droit : tourner / incliner la caméra.
  def camera_stick = Pad.right_stick

  def arrows_x = (held?(RIGHT) ? 1 : 0) - (held?(LEFT) ? 1 : 0)
  def arrows_y = (held?(DOWN) ? 1 : 0) - (held?(UP) ? 1 : 0)
end
