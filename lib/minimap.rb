require_relative "textures"

# Minimap en bas à gauche : nord en haut, centrée sur le joueur.
# Le plan de la ville est dessiné UNE fois dans une image (2 px par case),
# puis on n'en affiche qu'une fenêtre autour du joueur (Gosu.clip_to).
class Minimap
  SIZE   = 210 # côté de la minimap à l'écran (px)
  MARGIN = 16
  SCALE  = 3.4 # pixels écran par case de la ville
  PX     = 2   # pixels de l'image par case

  COLORS = {
    road:     [62, 62, 68],
    sidewalk: [148, 146, 140],
    park:     [70, 128, 62],
    water:    [52, 104, 140],
    plaza:    [186, 178, 160],
    lot:      [110, 110, 114],
    outside:  [30, 30, 30]
  }.freeze

  FRAME  = Gosu::Color.rgba(20, 20, 24, 230)
  BORDER = Gosu::Color.rgba(230, 230, 220, 255)
  BACK   = Gosu::Color.rgba(30, 30, 34, 255)
  PLAYER = Gosu::Color.rgba(255, 255, 255, 255)
  OUTLINE = Gosu::Color.rgba(0, 0, 0, 255)
  PARKED = Gosu::Color.rgba(150, 150, 150, 255)
  TARGET = Gosu::Color.rgba(255, 210, 40, 255)

  def initialize(city, font)
    @city = city
    @font = font
    @image = build_image
    @car_colors = {}
  end

  # (fx, fy, angle) : position et orientation du joueur (ou de sa voiture).
  # target : [x, y] de l'objectif de mission (repère jaune), ou nil.
  # route : itinéraire GPS (points monde), ou nil.
  def draw(fx, fy, angle, cars, traffic, driving, target = nil, route = nil)
    x0 = MARGIN
    y0 = Config::HEIGHT - MARGIN - SIZE
    z = 20
    Gosu.draw_rect(x0, y0, SIZE, SIZE, BACK, z)

    t = Config::TILE.to_f
    cx = x0 + SIZE / 2.0
    cy = y0 + SIZE / 2.0
    draw_map(fx / t * PX, fy / t * PX, x0, y0, z)

    # monde -> minimap
    to_map = ->(wx, wy) { [cx + (wx - fx) / t * SCALE, cy + (wy - fy) / t * SCALE] }
    cars.each do |car|
      next if car.equal?(driving)

      mx, my = to_map.(car.x, car.y)
      next if mx < x0 + 3 || mx > x0 + SIZE - 3 || my < y0 + 3 || my > y0 + SIZE - 3

      col = traffic.driver_of(car) ? car_color(car.color) : PARKED
      Gosu.draw_rect(mx - 2.5, my - 2.5, 5, 5, OUTLINE, z)
      Gosu.draw_rect(mx - 1.5, my - 1.5, 3, 3, col, z)
    end
    draw_route(route.map { |p| to_map.(*p) }, x0, y0, z) if route
    draw_target(to_map.(*target), x0, y0, z) if target
    draw_arrow(cx, cy, angle, z)

    # Cadre par-dessus (il masque aussi le léger débordement de la carte).
    frame(x0 - 4, y0 - 4, SIZE + 8, 4, FRAME, z + 1)
    frame(x0 - 2, y0 - 2, SIZE + 4, 2, BORDER, z + 1)
    @font.draw_text("N", x0 + SIZE / 2 - 5, y0 - 4 - 20, z, 1, 1, BORDER)
  end

  private

  # Affiche la portion du plan centrée sur (icx, icy) (en pixels de l'image).
  # Gosu.clip_to ne marche pas dans Gosu.render (captures) : on découpe donc
  # l'image avec subimage, à la position entière la plus proche.
  def draw_map(icx, icy, x0, y0, z)
    k = SCALE / PX # pixels écran par pixel de l'image
    half = SIZE / 2.0 / k
    src_x = icx - half
    src_y = icy - half
    sx = [src_x.floor, 0].max
    sy = [src_y.floor, 0].max
    ex = [(icx + half).ceil + 1, @image.width].min
    ey = [(icy + half).ceil + 1, @image.height].min
    return if ex <= sx || ey <= sy

    sub = @image.subimage(sx, sy, ex - sx, ey - sy)
    sub.draw(x0 + (sx - src_x) * k, y0 + (sy - src_y) * k, z, k, k)
  end

  ROUTE = Gosu::Color.rgba(220, 90, 230, 255)

  # Itinéraire GPS : trait épais (petits carrés), découpé au bord de la carte.
  def draw_route(pts, x0, y0, z)
    dots = []
    pts.each_cons(2) do |(ax, ay), (bx, by)|
      n = [(Math.hypot(bx - ax, by - ay) / 2).ceil, 1].max
      (0..n).each do |k|
        x = ax + (bx - ax) * k / n
        y = ay + (by - ay) * k / n
        dots << [x, y] if x.between?(x0 + 4, x0 + SIZE - 4) && y.between?(y0 + 4, y0 + SIZE - 4)
      end
    end
    dots.each { |x, y| Gosu.draw_rect(x - 3, y - 3, 6, 6, OUTLINE, z) }
    dots.each { |x, y| Gosu.draw_rect(x - 2, y - 2, 4, 4, ROUTE, z) }
  end

  # Repère de l'objectif ; hors de la carte, il reste collé au bord, dans sa
  # direction.
  def draw_target((mx, my), x0, y0, z)
    m = 7
    mx = mx.clamp(x0 + m, x0 + SIZE - m)
    my = my.clamp(y0 + m, y0 + SIZE - m)
    Gosu.draw_rect(mx - 6, my - 6, 12, 12, OUTLINE, z)
    Gosu.draw_rect(mx - 4, my - 4, 8, 8, TARGET, z)
  end

  # Un cadre de largeur w autour d'une zone (4 bandes).
  def frame(x, y, size, w, col, z)
    Gosu.draw_rect(x, y, size, w, col, z)
    Gosu.draw_rect(x, y + size - w, size, w, col, z)
    Gosu.draw_rect(x, y, w, size, col, z)
    Gosu.draw_rect(x + size - w, y, w, size, col, z)
  end

  def car_color(rgb)
    @car_colors[rgb] ||= Gosu::Color.rgba(*rgb[0, 3], 255)
  end

  # Flèche du joueur, orientée comme lui (angle Gosu : 0 = haut).
  def draw_arrow(cx, cy, angle, z)
    pts = [[0, -8], [6, 6], [0, 3], [-6, 6]].map do |px, py|
      a = angle * Math::PI / 180
      [cx + px * Math.cos(a) - py * Math.sin(a), cy + px * Math.sin(a) + py * Math.cos(a)]
    end
    # contour (flèche un peu plus grande, en noir) puis flèche blanche
    big = pts.map { |x, y| [cx + (x - cx) * 1.35, cy + (y - cy) * 1.35] }
    [[big, OUTLINE], [pts, PLAYER]].each do |p, col|
      Gosu.draw_triangle(p[0][0], p[0][1], col, p[1][0], p[1][1], col, p[2][0], p[2][1], col, z)
      Gosu.draw_triangle(p[0][0], p[0][1], col, p[2][0], p[2][1], col, p[3][0], p[3][1], col, z)
    end
  end

  # Le plan : 2 px par case ; les bâtiments prennent la couleur de leur toit,
  # avec un liseré sombre pour séparer les bâtiments voisins.
  def build_image
    w = @city.width * PX
    h = @city.height * PX
    c = Canvas.new(w, h)
    @city.height.times do |ty|
      @city.width.times do |tx|
        kind = @city.kind(tx, ty)
        rgb = if kind == :building
                b = @city.building_at(tx, ty)
                base = Textures::ROOF_COLORS.fetch(b.style)[0, 3]
                edge = tx == b.tx || ty == b.ty || tx == b.tx + b.tw - 1 || ty == b.ty + b.th - 1
                base.map { |v| (v * (edge ? 0.6 : 0.9)).round }
              else
                COLORS.fetch(kind, COLORS[:outside])
              end
        PX.times { |dy| PX.times { |dx| c.set(tx * PX + dx, ty * PX + dy, [*rgb, 255]) } }
      end
    end
    Gosu::Image.new(c, retro: true)
  end
end
