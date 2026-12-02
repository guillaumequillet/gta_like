# Génération de textures pixel-art par code : la toile (Canvas) et les
# outils communs (ellipses, contours, teintes, ombres).
#
# Gosu::Image.new accepte tout objet qui répond à columns / rows / to_blob :
# c'est le rôle de Canvas.
class Canvas
  attr_reader :columns, :rows

  def initialize(width, height, color = [0, 0, 0, 0])
    @columns = width
    @rows    = height
    @pixels  = Array.new(width * height) { color }
  end

  def set(x, y, color)
    return if x < 0 || y < 0 || x >= @columns || y >= @rows

    @pixels[y * @columns + x] = color
  end

  def get(x, y)
    @pixels[y * @columns + x]
  end

  def to_blob
    @pixels.flatten.pack("C*")
  end

  # Image finie : ses pixels, figés une fois pour toutes. Ce n'est pas une
  # Gosu::Image : ces images ne servent qu'à OpenGL (atlas, tuiles du sol),
  # et relire les pixels d'une Gosu::Image (to_blob) les redemande à la
  # carte graphique, très lentement (c'était l'essentiel du chargement).
  def to_image = Picture.new(@columns, @rows, to_blob.freeze)
end

# Image prête à l'emploi : largeur, hauteur, pixels RGBA (comme une Gosu::Image
# pour Gosu::Image.new, l'atlas et les tuiles du sol).
Picture = Struct.new(:width, :height, :to_blob) do
  def columns = width
  def rows = height
end

module Textures
  module_function

  def fill_ellipse(c, cx, cy, rx, ry, color)
    c.rows.times do |y|
      c.columns.times do |x|
        nx = (x + 0.5 - (cx + 0.5)) / rx
        ny = (y + 0.5 - (cy + 0.5)) / ry
        c.set(x, y, color) if nx * nx + ny * ny <= 1.0
      end
    end
  end

  # Contour sombre autour des pixels opaques, pour bien lire la silhouette.
  def outline(c, color)
    opaque = ->(x, y) { x >= 0 && y >= 0 && x < c.columns && y < c.rows && c.get(x, y)[3] > 0 }
    edges = []
    c.rows.times do |y|
      c.columns.times do |x|
        next if opaque.(x, y)

        edges << [x, y] if [[1, 0], [-1, 0], [0, 1], [0, -1]].any? { |dx, dy| opaque.(x + dx, y + dy) }
      end
    end
    edges.each { |x, y| c.set(x, y, color) }
  end

  def shade(color, delta)
    r, g, b, a = color
    [(r + delta).clamp(0, 255), (g + delta).clamp(0, 255), (b + delta).clamp(0, 255), a]
  end

  # Copie d'une image avec un trait d'1 pixel sur les bords demandés
  # (sides : :left, :right, :top, :bottom), de la couleur donnée : contour
  # d'un immeuble ou d'un groupe de stores, pas de chaque case.
  Edged = Struct.new(:width, :height, :to_blob)

  def edged(img, color, sides)
    @edged ||= {}
    @edged[[img.object_id, color, sides]] ||= begin
      w = img.width
      h = img.height
      blob = img.to_blob.dup
      px = [*color[0, 3], 255].pack("C4")
      set = ->(x, y) { blob[(y * w + x) * 4, 4] = px }
      h.times { |y| set.(0, y) } if sides.include?(:left)
      h.times { |y| set.(w - 1, y) } if sides.include?(:right)
      w.times { |x| set.(x, 0) } if sides.include?(:top)
      w.times { |x| set.(x, h - 1) } if sides.include?(:bottom)
      Edged.new(w, h, blob)
    end
  end

  # Ombre ovale douce.
  def blob_shadow(w, h)
    c = Canvas.new(w, h)
    fill_ellipse(c, w / 2.0 - 0.5, h / 2.0 - 0.5, w / 2.0, h / 2.0, [0, 0, 0, 55])
    fill_ellipse(c, w / 2.0 - 0.5, h / 2.0 - 0.5, w / 2.0 - 2, h / 2.0 - 2, [0, 0, 0, 75])
    c.to_image
  end

  # Contour sur le bord de l'image elle-même.
  def outline_rect(c, color)
    c.columns.times { |x| c.set(x, 0, color); c.set(x, c.rows - 1, color) }
    c.rows.times { |y| c.set(0, y, color); c.set(c.columns - 1, y, color) }
  end
end
