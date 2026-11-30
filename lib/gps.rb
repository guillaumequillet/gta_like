require_relative "city"

# GPS : itinéraire par les rues entre deux points de la ville.
# Les routes forment une grille : les carrefours (kx, ky) sont reliés à leurs
# voisins par des tronçons droits. On rattache le départ et l'arrivée au
# tronçon le plus proche, puis on passe par les carrefours (trajet en L,
# aussi court que n'importe quel autre sur une grille).
class Gps
  def initialize(city)
    @city = city
    @kmax = city.blocks_x # carrefours : 0..kmax, 0..lmax
    @lmax = city.blocks_y
  end

  # Liste de points monde, de (x0, y0) jusqu'à (x1, y1), en suivant les rues.
  def route(x0, y0, x1, y1)
    sp, s_ends = snap(x0, y0)
    ep, e_ends = snap(x1, y1)
    # même tronçon : tout droit
    return [[x0, y0], sp, ep, [x1, y1]] if s_ends.sort == e_ends.sort

    best = nil
    s_ends.each do |a|
      e_ends.each do |b|
        pa = node(*a)
        pb = node(*b)
        len = dist(sp, pa) + (pa[0] - pb[0]).abs + (pa[1] - pb[1]).abs + dist(pb, ep)
        best = [len, a, b] if best.nil? || len < best[0]
      end
    end
    _, a, b = best
    pa = node(*a)
    pb = node(*b)
    corner = [pb[0], pa[1]] # d'abord en x, puis en y
    [[x0, y0], sp, pa, corner, pb, ep, [x1, y1]]
  end

  # Longueur d'un itinéraire (pixels monde).
  def self.length(route) = route.each_cons(2).sum { |a, b| Gosu.distance(*a, *b) }

  private

  def node(kx, ky) = @city.intersection_center(kx, ky)
  def dist(a, b) = Math.hypot(a[0] - b[0], a[1] - b[1])

  # Point le plus proche sur l'axe d'une route, et les deux carrefours qui
  # encadrent ce tronçon.
  def snap(x, y)
    t = Config::TILE
    fx = x.to_f / t / City::PERIOD - City::ROAD / 2.0 / City::PERIOD # en "carrefours"
    fy = y.to_f / t / City::PERIOD - City::ROAD / 2.0 / City::PERIOD
    kx = fx.round.clamp(0, @kmax)
    ky = fy.round.clamp(0, @lmax)
    vx, = node(kx, 0) # route verticale la plus proche
    _, hy = node(0, ky) # route horizontale la plus proche
    if (x - vx).abs <= (y - hy).abs
      j = fy.floor.clamp(0, @lmax - 1)
      ylo = node(kx, j)[1]
      yhi = node(kx, j + 1)[1]
      [[vx, y.clamp(ylo, yhi)], [[kx, j], [kx, j + 1]]]
    else
      i = fx.floor.clamp(0, @kmax - 1)
      xlo = node(i, ky)[0]
      xhi = node(i + 1, ky)[0]
      [[x.clamp(xlo, xhi), hy], [[i, ky], [i + 1, ky]]]
    end
  end
end
