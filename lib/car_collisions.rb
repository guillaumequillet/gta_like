# Chocs entre voitures.
#
# 1. Détection : théorème des axes séparateurs (SAT). Deux rectangles tournés
#    se touchent si, sur CHACUN des 4 axes (2 par voiture), leurs projections
#    se chevauchent. L'axe où le chevauchement est le plus petit donne la
#    direction (normale) et la profondeur de la pénétration.
# 2. Séparation : on écarte les deux voitures de cette profondeur.
# 3. Impulsion au point de contact : elle change la vitesse ET la rotation,
#    un choc sur l'aile arrière fait donc partir la voiture en tête-à-queue.
module CarCollisions
  RESTITUTION = 0.25 # 0 = choc mou, 1 = rebond parfait
  FRICTION    = 0.3  # frottement entre carrosseries au contact
  MAX_SPIN    = 420.0
  RAD = Math::PI / 180

  module_function

  # Renvoie la liste des chocs de cette image : [[x, y, force, a, b], ...]
  # (pour le son et les dégâts).
  def resolve_all(cars, map)
    big = Car::TYPES.values.map { |t| Math.hypot(t[:width], t[:length]) }.max
    reach = big # au-delà, contact impossible
    hits = []
    cars.each_with_index do |a, i|
      cars[(i + 1)..].each do |b|
        next if (a.x - b.x).abs > reach || (a.y - b.y).abs > reach

        j = resolve(a, b, map)
        hits << [(a.x + b.x) / 2, (a.y + b.y) / 2, j, a, b] if j.positive?
      end
    end
    hits
  end

  # Renvoie la force du choc (0 si pas de contact).
  def resolve(a, b, map)
    hit = overlap(a, b)
    return 0 unless hit

    nx, ny, depth = hit
    separate(a, b, nx, ny, depth, map)

    px, py = contact_point(a, b)
    impulse(a, b, nx, ny, px, py)
  end

  # SAT : [nx, ny, profondeur] avec la normale orientée de a vers b, ou nil.
  def overlap(a, b)
    ca = a.corners
    cb = b.corners
    best = nil
    (a.axes + b.axes).each do |ax, ay|
      a_min, a_max = ca.map { |x, y| x * ax + y * ay }.minmax
      b_min, b_max = cb.map { |x, y| x * ax + y * ay }.minmax
      depth = [a_max, b_max].min - [a_min, b_min].max
      return nil if depth <= 0 # un axe sépare les deux : pas de contact

      best = [ax, ay, depth] if best.nil? || depth < best[2]
    end
    nx, ny, depth = best
    # orientée de a vers b
    if (b.x - a.x) * nx + (b.y - a.y) * ny < 0
      nx = -nx
      ny = -ny
    end
    [nx, ny, depth]
  end

  def separate(a, b, nx, ny, depth, map)
    half = depth / 2.0 + 0.05
    moved_a = a.try_push(-nx * half, -ny * half, map)
    moved_b = b.try_push(nx * half, ny * half, map)
    # si l'une est coincée contre un mur, l'autre recule de toute la profondeur
    b.try_push(nx * half, ny * half, map) unless moved_a
    a.try_push(-nx * half, -ny * half, map) unless moved_b
  end

  # Moyenne des coins de chaque voiture enfoncés dans l'autre.
  def contact_point(a, b)
    pts = a.corners.select { |x, y| b.contains?(x, y, 1) } +
          b.corners.select { |x, y| a.contains?(x, y, 1) }
    return [(a.x + b.x) / 2, (a.y + b.y) / 2] if pts.empty?

    [pts.sum(&:first) / pts.size, pts.sum(&:last) / pts.size]
  end

  def impulse(a, b, nx, ny, px, py)
    rax = px - a.x
    ray = py - a.y
    rbx = px - b.x
    rby = py - b.y
    wa = a.spin * RAD
    wb = b.spin * RAD

    # vitesse de chaque voiture AU point de contact (translation + rotation)
    vax = a.vx - wa * ray
    vay = a.vy + wa * rax
    vbx = b.vx - wb * rby
    vby = b.vy + wb * rbx
    rvx = vbx - vax
    rvy = vby - vay
    vn = rvx * nx + rvy * ny
    return 0 if vn >= 0 # elles s'éloignent déjà

    ra_n = rax * ny - ray * nx
    rb_n = rbx * ny - rby * nx
    # masses et inerties : une camionnette bouscule davantage une voiture
    k = 1 / a.mass + 1 / b.mass
    j = -(1 + RESTITUTION) * vn / (k + ra_n**2 / a.inertia + rb_n**2 / b.inertia)
    apply(a, b, nx * j, ny * j, rax, ray, rbx, rby)

    # Frottement le long du contact (les tôles "accrochent").
    tx = -ny
    ty = nx
    vt = rvx * tx + rvy * ty
    ra_t = rax * ty - ray * tx
    rb_t = rbx * ty - rby * tx
    jt = -vt / (k + ra_t**2 / a.inertia + rb_t**2 / b.inertia)
    jt = jt.clamp(-FRICTION * j, FRICTION * j)
    apply(a, b, tx * jt, ty * jt, rax, ray, rbx, rby)

    j
  end

  # Impulsion (jx, jy) reçue par b, et l'opposée par a.
  def apply(a, b, jx, jy, rax, ray, rbx, rby)
    a.vx -= jx / a.mass
    a.vy -= jy / a.mass
    b.vx += jx / b.mass
    b.vy += jy / b.mass
    a.spin = (a.spin - (rax * jy - ray * jx) / a.inertia / RAD).clamp(-MAX_SPIN, MAX_SPIN)
    b.spin = (b.spin + (rbx * jy - rby * jx) / b.inertia / RAD).clamp(-MAX_SPIN, MAX_SPIN)
  end
end
