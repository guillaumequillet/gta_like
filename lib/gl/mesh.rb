require_relative "../geom"

# Assemble des triangles pour OpenGL.
# Chaque sommet : position (x, y, z), texture (u, v), normale (nx, ny, nz),
# couleur (r, g, b, a) qui multiplie la texture -> 12 nombres.
#
# Repère du monde : x vers la droite, y vers le BAS de l'écran, z vers le haut.
class Mesh
  FLOATS = 12
  WHITE = [1.0, 1.0, 1.0, 1.0].freeze
  UP = [0.0, 0.0, 1.0].freeze
  NORMALS = { north: [0.0, -1.0, 0.0], south: [0.0, 1.0, 0.0],
              west: [-1.0, 0.0, 0.0], east: [1.0, 0.0, 0.0] }.freeze
  # Direction au sol (dx, dy) -> côté d'une boîte.
  FACE_OF = { [0, -1] => :north, [0, 1] => :south, [-1, 0] => :west, [1, 0] => :east }.freeze

  # Les 4 côtés d'une boîte avec la même apparence (pour Mesh#box).
  def self.sides(uv, color) = NORMALS.keys.to_h { |k| [k, [uv, color]] }

  # Couleur [r, g, b(, a)] 0..255 -> [r, g, b, a] 0..1
  def self.rgba(c) = [c[0] / 255.0, c[1] / 255.0, c[2] / 255.0, (c[3] || 255) / 255.0]

  attr_reader :data

  def initialize
    @data = []
  end

  def count = @data.size / FLOATS
  def empty? = @data.empty?

  # Monte de dz tous les sommets ajoutés depuis le n° "first".
  def lift(first, dz)
    return if dz.zero?

    (first...count).each { |i| @data[i * FLOATS + 2] += dz }
  end

  # Quadrilatère : p0, p1 en haut de l'image, p2, p3 en bas.
  # c_top / c_bottom : couleurs des sommets du haut / du bas (dégradé possible).
  # (tout d'un seul push : c'est la boucle la plus appelée du chargement)
  def quad(p0, p1, p2, p3, uv, normal, c_top = WHITE, c_bottom = c_top)
    u0, v0, u1, v1 = uv
    nx, ny, nz = normal
    tr, tg, tb, ta = c_top
    br, bg, bb, ba = c_bottom
    @data.push(p0[0], p0[1], p0[2], u0, v0, nx, ny, nz, tr, tg, tb, ta,
               p1[0], p1[1], p1[2], u1, v0, nx, ny, nz, tr, tg, tb, ta,
               p2[0], p2[1], p2[2], u1, v1, nx, ny, nz, br, bg, bb, ba,
               p0[0], p0[1], p0[2], u0, v0, nx, ny, nz, tr, tg, tb, ta,
               p2[0], p2[1], p2[2], u1, v1, nx, ny, nz, br, bg, bb, ba,
               p3[0], p3[1], p3[2], u0, v1, nx, ny, nz, br, bg, bb, ba)
  end

  # Rectangle horizontal à la hauteur z (haut de l'image vers le nord).
  def flat(x0, y0, x1, y1, z, uv, color = WHITE)
    quad([x0, y0, z], [x1, y0, z], [x1, y1, z], [x0, y1, z], uv, UP, color)
  end

  # Rectangle horizontal tourné (angle Gosu en degrés : 0 = haut de l'image
  # vers le nord), centré en (x, y), de taille w x h.
  def flat_rot(x, y, z, w, h, angle, uv, color = WHITE)
    fx, fy = Geom.forward(angle) # "haut" de l'image
    rx = -fy                     # "droite" de l'image
    ry = fx
    hw = w / 2.0
    hh = h / 2.0
    corner = ->(sx, sy) { [x + rx * sx * hw + fx * sy * hh, y + ry * sx * hw + fy * sy * hh, z] }
    quad(corner.(-1, 1), corner.(1, 1), corner.(1, -1), corner.(-1, -1), uv, UP, color)
  end

  # Image debout ("billboard") posée au sol en (x, y), face à la caméra :
  # (rx, ry) = direction "droite de l'écran" au sol. mirror : image retournée.
  # z : hauteur du bas de l'image (petit rebond de la marche).
  def billboard(x, y, w, h, rx, ry, uv, mirror = false, color = WHITE, z: 0.0)
    u0, v0, u1, v1 = uv
    u0, u1 = u1, u0 if mirror
    hx = rx * w / 2.0
    hy = ry * w / 2.0
    quad([x - hx, y - hy, z + h], [x + hx, y + hy, z + h], [x + hx, y + hy, z], [x - hx, y - hy, z],
         [u0, v0, u1, v1], UP, color)
  end

  # Image centrée en c = [x, y, z], de taille w x h, tendue sur les axes
  # right et up (vecteurs unitaires) : sert aux images face à la caméra.
  def sprite(c, w, h, right, up, uv, color = WHITE)
    hw = w / 2.0
    hh = h / 2.0
    pt = ->(sx, sy) { (0..2).map { |i| c[i] + right[i] * sx * hw + up[i] * sy * hh } }
    quad(pt.(-1, 1), pt.(1, 1), pt.(1, -1), pt.(-1, -1), uv, UP, color)
  end

  # Image posée par son milieu bas en "base", tendue sur right (largeur) et
  # up (hauteur) : arbres face à la caméra, poteaux qui tombent...
  def standing(base, w, h, right, up, uv, mirror = false, color = WHITE)
    u0, v0, u1, v1 = uv
    u0, u1 = u1, u0 if mirror
    hw = w / 2.0
    pt = ->(sx, sy) { (0..2).map { |i| base[i] + right[i] * sx * hw + up[i] * sy * h } }
    quad(pt.(-1, 1), pt.(1, 1), pt.(1, 0), pt.(-1, 0), [u0, v0, u1, v1], UP, color)
  end

  # Boîte de (x0, y0) à (x1, y1), de la hauteur z0 à z1.
  # sides : { côté => [uv, couleur] } pour les 4 côtés ; top : [uv, couleur].
  # (pas de dessous : on ne le voit jamais d'en haut)
  def box(x0, y0, x1, y1, z0, z1, sides, top)
    faces = {
      south: [[x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0]],
      north: [[x1, y0, z1], [x0, y0, z1], [x0, y0, z0], [x1, y0, z0]],
      west:  [[x0, y0, z1], [x0, y1, z1], [x0, y1, z0], [x0, y0, z0]],
      east:  [[x1, y1, z1], [x1, y0, z1], [x1, y0, z0], [x1, y1, z0]]
    }
    faces.each do |side, pts|
      uv, color = sides.fetch(side)
      quad(*pts, uv, NORMALS[side], color)
    end
    uv, color = top
    flat(x0, y0, x1, y1, z1, uv, color)
  end

  # Boîte tournée vers (fx, fy) (vecteur unitaire au sol), centrée en (x, y) :
  # demi-profondeur hf (vers l'avant), demi-largeur hr. front : [uv, couleur]
  # de la face avant ; other : les autres faces et le dessus.
  def obox(x, y, fx, fy, hf, hr, z0, z1, front, other)
    rx = -fy # droite, vue de devant
    ry = fx
    pt = ->(f, r, z) { [x + fx * f * hf + rx * r * hr, y + fy * f * hf + ry * r * hr, z] }
    faces = [
      [[1, -1], [1, 1], [fx, fy], front],      # avant
      [[-1, 1], [-1, -1], [-fx, -fy], other],  # arrière
      [[-1, -1], [1, -1], [-rx, -ry], other],  # gauche
      [[1, 1], [-1, 1], [rx, ry], other]       # droite
    ]
    faces.each do |(fa, ra), (fb, rb), (nx, ny), (uv, color)|
      quad(pt.(fa, ra, z1), pt.(fb, rb, z1), pt.(fb, rb, z0), pt.(fa, ra, z0), uv, [nx.to_f, ny.to_f, 0.0], color)
    end
    uv, color = other
    quad(pt.(-1, -1, z1), pt.(-1, 1, z1), pt.(1, 1, z1), pt.(1, -1, z1), uv, UP, color)
  end

  # Boîte allongée selon un axe quelconque : de "base" sur "length" pixels
  # dans la direction "axis" (vecteur unitaire 3D), section carrée de demi-côté
  # "half". "side" : un vecteur perpendiculaire à l'axe (orientation de la section).
  def beam(base, axis, length, half, side, uv, color)
    up = [axis[1] * side[2] - axis[2] * side[1], axis[2] * side[0] - axis[0] * side[2],
          axis[0] * side[1] - axis[1] * side[0]] # troisième direction
    neg = ->(v) { v.map(&:-@) }
    # point : à t le long de l'axe, décalé de n * half (la face) et d * k * half (en travers)
    at = ->(t, n, d, k) { (0..2).map { |i| base[i] + axis[i] * t + n[i] * half + d[i] * k * half } }
    # les 4 faces latérales : normale n, et d la direction "en travers" de la face
    [[side, up], [neg.(side), up], [up, side], [neg.(up), side]].each do |n, d|
      quad(at.(length, n, d, -1), at.(length, n, d, 1), at.(0, n, d, 1), at.(0, n, d, -1), uv, n, color)
    end
    # bout du poteau (du côté de length)
    tip = ->(s, u) { (0..2).map { |i| base[i] + axis[i] * length + side[i] * s * half + up[i] * u * half } }
    quad(tip.(-1, -1), tip.(1, -1), tip.(1, 1), tip.(-1, 1), uv, axis, color)
  end
end
