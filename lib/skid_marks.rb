# Traces de pneus au sol : de petits segments sombres laissés par les roues
# qui glissent. Les plus anciens disparaissent quand on dépasse MAX.
class SkidMarks
  MAX       = 4000 # segments gardés en mémoire
  MIN_STEP  = 2.0  # distance minimale entre deux points d'une trace
  HALF_W    = 1.0  # demi-largeur d'une trace (pixels monde)

  attr_reader :total # nombre de segments créés depuis le début (pour OpenGL)

  def initialize
    @segs = [] # [x1, y1, x2, y2]
    @total = 0
    @last = {} # voiture -> dernière position de chaque roue (ou nil)
  end

  # À appeler à chaque image pour chaque voiture.
  def track(car)
    wheels = car.wheels
    active = [car.rear_skid, car.rear_skid, car.front_skid, car.front_skid]
    last = @last[car] ||= Array.new(4)

    wheels.each_with_index do |(x, y), i|
      unless active[i]
        last[i] = nil # la trace s'interrompt
        next
      end

      if last[i].nil?
        last[i] = [x, y]
      elsif Math.hypot(x - last[i][0], y - last[i][1]) >= MIN_STEP
        @segs << [last[i][0], last[i][1], x, y]
        @total += 1
        last[i] = [x, y]
      end
    end
    @segs.shift(@segs.size - MAX) if @segs.size > MAX
  end

  # Les segments créés après les "count" premiers : [[n° global, segment], ...]
  def since(count)
    n = [@total - count, @segs.size].min
    return [] if n <= 0

    first = @total - n
    @segs.last(n).each_with_index.map { |seg, i| [first + i, seg] }
  end

  # Une voiture disparaît : on oublie ses dernières positions de roues.
  def forget(car)
    @last.delete(car)
  end
end
