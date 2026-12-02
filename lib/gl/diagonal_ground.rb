# Sol de la grande diagonale : sa chaussée et ses trottoirs sont des bandes
# droites (les cases du sol, carrées, feraient des marches d'escalier),
# découpées au rectangle de chaque pâté traversé, posées par-dessus les
# cases (dessinées avec un léger décalage de profondeur), avec les faces des
# bordures et la ligne jaune du milieu.
#
# Sommets au format du sol (x, y, z, u, v, couche). Pour les surfaces, la
# texture suit le monde : u, v = position / 16 + WORLD (repéré par le shader).
module DiagonalGround
  WORLD = 1000.0
  DASH = [10.0, 24.0].freeze # trait / période de la ligne du milieu (px)

  module_function

  # tiles : { road:, walk:, curb:, paint: } -> numéro de couche
  def vertices(city, tiles)
    verts = []
    t = Config::TILE
    half = city.diag_half
    out = city.diag_corridor
    city.diagonal_segments.each do |a, c, b|
      len = Math.hypot(c[0] - a[0], c[1] - a[1])
      u = [(c[0] - a[0]) / len, (c[1] - a[1]) / len]
      n = [-u[1], u[0]]
      rect = [b.tx * t, b.ty * t, (b.tx + b.tw) * t, (b.ty + b.th) * t]
      at = ->(s, d) { [a[0] + u[0] * s + n[0] * d, a[1] + u[1] * s + n[1] * d] }
      band = ->(d0, d1) { clip([at.(-len, d0), at.(2 * len, d0), at.(2 * len, d1), at.(-len, d1)], rect) }
      # sur la chaussée ? (pour savoir où le trottoir a une bordure)
      on_road = ->(x, y) { ((x - a[0]) * n[0] + (y - a[1]) * n[1]).abs < half || city.ground_z(x, y) < City::CURB_H }

      surface(verts, band.(-half, half), 0.0, tiles[:road])
      [[half, out], [-out, -half]].each do |d0, d1|
        poly = band.(d0, d1)
        surface(verts, poly, City::CURB_H, tiles[:walk])
        curb_faces(verts, poly, on_road, tiles[:curb])
      end
      # ligne du milieu, en pointillés
      (0...len).step(DASH[1]) do |s|
        dash = clip([at.(s, -1), at.(s + DASH[0], -1), at.(s + DASH[0], 1), at.(s, 1)], rect)
        surface(verts, dash, 0.05, tiles[:paint]) if dash.size >= 3
      end
    end
    verts
  end

  # Polygone convexe -> triangles (en éventail), texture suivant le monde.
  def surface(verts, poly, z, layer)
    return if poly.size < 3

    (1...poly.size - 1).each do |i|
      [poly[0], poly[i], poly[i + 1]].each do |x, y|
        verts.push(x, y, z, x / Config::TILE + WORLD, y / Config::TILE + WORLD, layer)
      end
    end
  end

  # Faces verticales des bords du trottoir qui donnent sur la chaussée.
  def curb_faces(verts, poly, on_road, layer)
    return if poly.size < 3

    cx = poly.sum(&:first) / poly.size
    cy = poly.sum(&:last) / poly.size
    poly.each_with_index do |p, i|
      q = poly[(i + 1) % poly.size]
      mx = (p[0] + q[0]) / 2
      my = (p[1] + q[1]) / 2
      len = Math.hypot(q[0] - p[0], q[1] - p[1])
      next if len < 0.5

      # normale vers l'extérieur du polygone
      ox = (q[1] - p[1]) / len
      oy = -(q[0] - p[0]) / len
      ox, oy = -ox, -oy if (mx - cx) * ox + (my - cy) * oy < 0
      next unless on_road.(mx + ox * 1.5, my + oy * 1.5)

      h = City::CURB_H
      verts.push(p[0], p[1], h, 0, 0, layer, q[0], q[1], h, 1, 0, layer, q[0], q[1], 0, 1, 1, layer,
                 p[0], p[1], h, 0, 0, layer, q[0], q[1], 0, 1, 1, layer, p[0], p[1], 0, 0, 1, layer)
    end
  end

  # Découpe un polygone convexe par un rectangle [x0, y0, x1, y1]
  # (Sutherland-Hodgman, un bord après l'autre).
  def clip(poly, rect)
    x0, y0, x1, y1 = rect
    [[0, x0, 1], [0, x1, -1], [1, y0, 1], [1, y1, -1]].each do |k, lim, sign|
      inside = ->(p) { (p[k] - lim) * sign >= 0 }
      out = []
      poly.each_with_index do |p, i|
        q = poly[(i + 1) % poly.size]
        out << p if inside.(p)
        next if inside.(p) == inside.(q)

        f = (lim - p[k]) / (q[k] - p[k])
        out << [p[0] + (q[0] - p[0]) * f, p[1] + (q[1] - p[1]) * f]
      end
      poly = out
      return [] if poly.empty?
    end
    poly
  end
end
