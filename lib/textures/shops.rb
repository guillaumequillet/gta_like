# Commerces et lieux publics : enseignes (petite police de 3 x 5 pixels),
# hélisurface de l'hôpital, station-service (pompes, totem des prix, auvent).
module Textures
  module_function

  # Police pixel : 3 x 5, une chaîne par ligne ("X" = pixel allumé).
  FONT = {
    "A" => %w[.X. X.X XXX X.X X.X], "B" => %w[XX. X.X XX. X.X XX.], "C" => %w[XXX X.. X.. X.. XXX],
    "D" => %w[XX. X.X X.X X.X XX.], "E" => %w[XXX X.. XX. X.. XXX], "F" => %w[XXX X.. XX. X.. X..],
    "G" => %w[XXX X.. X.X X.X XXX], "H" => %w[X.X X.X XXX X.X X.X], "I" => %w[XXX .X. .X. .X. XXX],
    "L" => %w[X.. X.. X.. X.. XXX], "M" => %w[X.X XXX XXX X.X X.X], "N" => %w[XX. X.X X.X X.X X.X],
    "O" => %w[XXX X.X X.X X.X XXX], "P" => %w[XXX X.X XXX X.. X..], "Q" => %w[XXX X.X X.X XXX ..X],
    "R" => %w[XX. X.X XX. X.X X.X], "S" => %w[XXX X.. XXX ..X XXX], "T" => %w[XXX .X. .X. .X. .X.],
    "U" => %w[X.X X.X X.X X.X XXX], "V" => %w[X.X X.X X.X X.X .X.], "Z" => %w[XXX ..X .X. X.. XXX],
    "0" => %w[XXX X.X X.X X.X XXX], "1" => %w[.X. XX. .X. .X. XXX], "2" => %w[XXX ..X XXX X.. XXX],
    "3" => %w[XXX ..X .XX ..X XXX], "4" => %w[X.X X.X XXX ..X ..X], "5" => %w[XXX X.. XXX ..X XXX],
    "6" => %w[XXX X.. XXX X.X XXX], "7" => %w[XXX ..X .X. .X. .X.], "8" => %w[XXX X.X XXX X.X XXX],
    "9" => %w[XXX X.X XXX ..X XXX], "." => %w[... ... ... ... .X.], " " => %w[... ... ... ... ...],
    "+" => %w[... .X. XXX .X. ...]
  }.freeze

  # Largeur d'un texte (lettres de 3 pixels, 1 pixel d'écart), à l'échelle s.
  def text_width(text, s = 1) = (text.size * 4 - 1) * s

  def draw_text(c, text, x0, y0, color, s = 1)
    text.each_char.with_index do |ch, i|
      FONT.fetch(ch).each_with_index do |row, dy|
        row.each_char.with_index do |px, dx|
          next unless px == "X"

          s.times { |a| s.times { |b| c.set(x0 + (i * 4 + dx) * s + a, y0 + dy * s + b, color) } }
        end
      end
    end
  end

  # Texte de l'enseigne, couleurs du fond et des lettres, pictogramme.
  # (lettres claires et chaudes, croix verte ou rouge : elles brillent la nuit)
  SHOP_SIGNS = {
    boulangerie: ["BOULANGERIE", [116, 70, 40], [250, 222, 150]],
    pharmacie:   ["PHARMACIE", [28, 96, 58], [236, 240, 232], :green_cross],
    cafe:        ["CAFE", [128, 28, 36], [250, 222, 150]],
    tabac:       ["TABAC", [168, 36, 30], [250, 222, 150]],
    presse:      ["PRESSE", [30, 58, 124], [240, 240, 236]],
    fleuriste:   ["FLEURISTE", [54, 110, 60], [250, 236, 210]],
    supermarche: ["SUPERMARCHE", [196, 56, 30], [255, 232, 120]],
    hopital:     ["HOPITAL", [236, 238, 236], [204, 22, 22], :red_cross],
    boutique:    ["BOUTIQUE", [24, 86, 168], [252, 222, 60]],
    garage:      ["GARAGE", [50, 54, 60], [250, 222, 150]]
  }.freeze

  # Enseigne : texte centré sur un bandeau coloré cerné de sombre, avec un
  # pictogramme éventuel à gauche. s : taille des lettres (1 ou 2).
  def shop_sign(shop, s = 1)
    @shop_signs ||= {}
    @shop_signs[[shop, s]] ||= begin
      text, bg, fg, icon = SHOP_SIGNS.fetch(shop)
      bg = [*bg, 255]
      fg = [*fg, 255]
      pad = 2 * s
      icon_w = icon ? 5 * s + pad : 0
      w = text_width(text, s) + pad * 2 + icon_w
      h = 5 * s + pad * 2
      c = Canvas.new(w, h, bg)
      draw_text(c, text, pad + icon_w, pad, fg, s)
      if icon
        col = icon == :green_cross ? [70, 250, 100, 255] : [210, 20, 20, 255]
        cross = %w[.X. XXX .X.] # 3 x 3, agrandi
        k = (5 * s) / 3.0
        (0...5 * s).each do |y|
          (0...5 * s).each do |x|
            c.set(pad + x, pad + y, col) if cross[(y / k).floor.clamp(0, 2)][(x / k).floor.clamp(0, 2)] == "X"
          end
        end
      end
      outline_rect(c, shade(bg, -60))
      c.to_image
    end
  end

  # Hélisurface (n x n pixels) : cercle jaune, grand H blanc, sur fond vert sombre.
  def helipad(n)
    c = Canvas.new(n, n)
    r = n / 2.0
    fill_ellipse(c, r - 0.5, r - 0.5, r, r, [64, 92, 70, 255])
    fill_ellipse(c, r - 0.5, r - 0.5, r - 3, r - 3, [236, 204, 60, 255])
    fill_ellipse(c, r - 0.5, r - 0.5, r - 5, r - 5, [64, 92, 70, 255])
    h0 = (n * 0.3).round
    h1 = n - h0 - 1
    bar = (n * 0.09).round
    (h0..h1).each do |y|
      bar.times do |k|
        c.set(h0 + k, y, [240, 240, 236, 255])
        c.set(h1 - k, y, [240, 240, 236, 255])
      end
    end
    ((n / 2 - bar / 2)..(n / 2 + bar / 2)).each { |y| (h0..h1).each { |x| c.set(x, y, [240, 240, 236, 255]) } }
    c.to_image
  end

  STATION_BLUE = [24, 86, 168, 255].freeze
  STATION_YELLOW = [252, 222, 60, 255].freeze

  # Bandeau de l'auvent de la station (w x 5) : bleu, liseré jaune, "STATION"
  # au milieu (les lettres brillent la nuit).
  def canopy_band(w, text = "STATION")
    c = Canvas.new(w, 7, STATION_BLUE)
    w.times { |x| c.set(x, 6, STATION_YELLOW) }
    draw_text(c, text, (w - text_width(text)) / 2, 1, [250, 250, 246, 255]) if text
    c.to_image
  end

  # Dessous de l'auvent : panneaux lumineux sur fond clair.
  def canopy_under(w, h)
    c = Canvas.new(w, h, [200, 202, 206, 255])
    (6...w - 6).step(24) do |x|
      (6...h - 6).step(24) do |y|
        (0..9).each { |dx| (0..3).each { |dy| c.set(x + dx, y + dy, [255, 236, 170, 255]) } }
      end
    end
    c.to_image
  end

  # Face d'une pompe (6 x 13) : carrosserie blanche, bandeau bleu, écran,
  # pistolet sur le côté.
  def pump_face
    c = Canvas.new(6, 13, [228, 230, 232, 255])
    6.times { |x| c.set(x, 0, STATION_BLUE); c.set(x, 1, STATION_BLUE) }
    (1..4).each { |x| (3..5).each { |y| c.set(x, y, [70, 180, 120, 255]) } } # écran
    (8..11).each { |y| c.set(0, y, [30, 30, 34, 255]) }                         # tuyau
    c.set(1, 8, [30, 30, 34, 255])
    6.times { |x| c.set(x, 12, [120, 122, 126, 255]) }
    c.to_image
  end

  # Totem des prix (13 x 34) : logo en haut, trois prix lumineux.
  def totem_face
    c = Canvas.new(13, 34, [40, 42, 48, 255])
    (0..9).each { |y| 13.times { |x| c.set(x, y, STATION_BLUE) } }
    (2..7).each { |y| (2..10).each { |x| c.set(x, y, STATION_YELLOW) if (x - 6)**2 + (y - 4.5)**2 * 2 < 14 } }
    %w[189 179 099].each_with_index do |price, i|
      y = 12 + i * 7
      draw_text(c, price, 1, y, i.zero? ? [252, 222, 60, 255] : [250, 236, 170, 255])
    end
    outline_rect(c, [20, 20, 24, 255])
    c.to_image
  end
end
