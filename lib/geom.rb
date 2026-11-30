# Petits calculs de géométrie partagés.
#
# Repère du monde : x vers la droite (est), y vers le BAS (sud), z vers le haut.
# Angles "façon Gosu" : en degrés, 0 = vers le haut (nord), sens horaire.
module Geom
  module_function

  def rad(deg) = deg * Math::PI / 180

  # Direction au sol (vecteur unitaire) d'un angle : 0° -> [0, -1] (nord).
  def forward(deg)
    a = rad(deg)
    [Math.sin(a), -Math.cos(a)]
  end

  # La droite de cette direction : 0° -> [1, 0] (est).
  def right(deg)
    a = rad(deg)
    [Math.cos(a), Math.sin(a)]
  end

  # --- vecteurs 3D [x, y, z]

  def sub(a, b) = [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
  def dot(a, b) = a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
  def cross(a, b) = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]

  # Vecteur unitaire (nil pour un vecteur nul).
  def normalize(v)
    n = Math.sqrt(v.sum { |c| c * c })
    n < 1e-9 ? nil : v.map { |c| c / n }
  end
end
