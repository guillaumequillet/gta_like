require_relative "city"

# GPS : itinéraire par les rues entre deux points de la ville.
# Les carrefours (kx, ky) sont reliés à leurs voisins par des tronçons
# droits (horizontaux, verticaux ou en diagonale ; pas au-dessus de la
# rivière, sauf sur les ponts). On rattache le
# départ et l'arrivée au tronçon le plus proche, puis on cherche le plus
# court chemin entre carrefours (Dijkstra : la grille est petite).
class Gps
  def initialize(city)
    @city = city
    @edges = [] # tronçons : [[kx, ky], [kx2, ky2]]
    (0..city.blocks_x).each do |kx|
      (0..city.blocks_y).each do |ky|
        [[1, 0], [0, 1], [1, 1], [1, -1]].each do |dx, dy|
          @edges << [[kx, ky], [kx + dx, ky + dy]] if city.link?(kx, ky, dx, dy)
        end
      end
    end
  end

  # Liste de points monde, de (x0, y0) jusqu'à (x1, y1), en suivant les rues.
  def route(x0, y0, x1, y1)
    sp, s_ends = snap(x0, y0)
    ep, e_ends = snap(x1, y1)
    # même tronçon : tout droit
    return [[x0, y0], sp, ep, [x1, y1]] if s_ends.sort == e_ends.sort

    dist = shortest(s_ends.to_h { |a| [a, dist(sp, node(*a))] })
    best = e_ends.min_by { |b| dist.fetch(b, Float::INFINITY) + dist(node(*b), ep) }
    path = [best]
    path.unshift(@prev[path.first]) while @prev.key?(path.first)
    [[x0, y0], sp] + path.map { |k| node(*k) } + [ep, [x1, y1]]
  end

  # Longueur d'un itinéraire (pixels monde).
  def self.length(route) = route.each_cons(2).sum { |a, b| Gosu.distance(*a, *b) }

  private

  def node(kx, ky) = @city.intersection_center(kx, ky)
  def dist(a, b) = Math.hypot(a[0] - b[0], a[1] - b[1])

  # Distances depuis les carrefours de départ (distance initiale donnée) ;
  # @prev : carrefour précédent sur le meilleur chemin.
  def shortest(start)
    best = start.dup
    @prev = {}
    todo = start.keys
    done = {}
    until todo.empty?
      k = todo.min_by { |n| best[n] }
      todo.delete(k)
      next if done[k]

      done[k] = true
      @city.arms(*k).each do |dx, dy|
        n = [k[0] + dx, k[1] + dy]
        d = best[k] + dist(node(*k), node(*n))
        next unless d < best.fetch(n, Float::INFINITY)

        best[n] = d
        @prev[n] = k
        todo << n
      end
    end
    best
  end

  # Point le plus proche sur l'axe d'une route, et les deux carrefours qui
  # encadrent ce tronçon.
  def snap(x, y)
    @edges.map do |a, b|
      ax, ay = node(*a)
      bx, by = node(*b)
      vx = bx - ax
      vy = by - ay
      t = (((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)).clamp(0.0, 1.0)
      p = [ax + vx * t, ay + vy * t]
      [dist(p, [x, y]), p, [a, b]]
    end.min_by(&:first).drop(1)
  end
end
