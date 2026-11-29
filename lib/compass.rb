require "gosu"
require_relative "config"

# Boussole en haut de l'écran : une ligne fine, un repère au centre (la
# direction de la caméra) et des icônes rondes posées sur la ligne pour les
# objectifs. On tourne la caméra jusqu'à amener l'icône au centre.
class Compass
  WIDTH = 520   # longueur de la ligne (px écran)
  Y     = 30    # hauteur de la ligne
  SPAN  = 180.0 # degrés visibles sur toute la longueur

  LINE  = Gosu::Color.rgba(235, 235, 230, 150)
  SHADE = Gosu::Color.rgba(0, 0, 0, 90)
  DISC  = Gosu::Color.rgba(28, 28, 32, 235)
  RIM   = Gosu::Color.rgba(235, 235, 230, 255)
  WHITE = Gosu::Color.rgba(240, 240, 235, 255)
  NORTH = Gosu::Color.rgba(230, 70, 60, 255)
  MARK  = Gosu::Color.rgba(255, 210, 40, 255)

  # Pictogrammes 7 x 7 (x = pixel allumé).
  ICONS = {
    car:  ["       ", "  ###  ", " #   # ", "#######", "#######", " #   # ", "       "],
    flag: [" #     ", " ####  ", " ##### ", " ####  ", " #     ", " #     ", " #     "]
  }.freeze

  def initialize(font)
    @font = font
  end

  # heading : direction de la caméra (angle Gosu : 0 = nord, sens horaire).
  # marks : [[angle, :car | :flag], ...] objectifs à afficher.
  def draw(heading, marks = [])
    cx = Config::WIDTH / 2.0
    z = 30
    k = WIDTH / SPAN
    half = WIDTH / 2.0

    # ligne qui s'efface vers les bords (par petits morceaux)
    steps = 26
    steps.times do |i|
      a0 = -half + WIDTH * i / steps.to_f
      f = 1.0 - ((a0 + WIDTH / steps / 2.0).abs / half)**2
      col = Gosu::Color.rgba(LINE.red, LINE.green, LINE.blue, (LINE.alpha * f).round)
      Gosu.draw_rect(cx + a0, Y + 1, WIDTH / steps.to_f, 2, Gosu::Color.rgba(0, 0, 0, (SHADE.alpha * f).round), z)
      Gosu.draw_rect(cx + a0, Y, WIDTH / steps.to_f, 2, col, z)
    end

    # le nord : petit "N" rouge sur la ligne (s'il est dans le champ)
    dn = Gosu.angle_diff(heading, 0) * k
    if dn.abs < half - 12
      w = @font.text_width("N")
      @font.draw_text("N", cx + dn - w / 2 + 1, Y - 21, z, 1, 1, Gosu::Color::BLACK)
      @font.draw_text("N", cx + dn - w / 2, Y - 22, z, 1, 1, NORTH)
    end

    # repère du centre : petit disque avec un triangle
    disc(cx, Y + 1, 6, z)
    Gosu.draw_triangle(cx, Y - 3, WHITE, cx + 3.5, Y + 3, WHITE, cx - 3.5, Y + 3, WHITE, z)

    marks.each do |angle, icon|
      dx = (Gosu.angle_diff(heading, angle) * k).clamp(-half + 10, half - 10) # collée au bord si hors champ
      draw_icon(cx + dx, Y + 1, icon, z)
    end
  end

  private

  # Icône ronde : disque sombre, liseré clair, pictogramme jaune.
  def draw_icon(x, y, icon, z)
    disc(x, y, 9, z)
    rows = ICONS.fetch(icon)
    s = 2 # taille d'un pixel du pictogramme
    ox = x - 7 * s / 2.0
    oy = y - 7 * s / 2.0
    rows.each_with_index do |row, j|
      row.each_char.with_index do |ch, i|
        Gosu.draw_rect(ox + i * s, oy + j * s, s, s, MARK, z) if ch == "#"
      end
    end
  end

  # Disque "pixel" (bandes horizontales) avec un liseré.
  def disc(x, y, r, z)
    (-r..r).each do |dy|
      w = Math.sqrt(r * r - dy * dy).round
      Gosu.draw_rect(x - w - 1, y + dy, 2 * w + 2, 1, RIM, z)
    end
    (-(r - 1)..(r - 1)).each do |dy|
      w = Math.sqrt((r - 1)**2 - dy * dy).round
      Gosu.draw_rect(x - w, y + dy, 2 * w, 1, DISC, z)
    end
  end
end
