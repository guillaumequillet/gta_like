# Ciel (panorama enroulé autour de la caméra) et bouffées de fumée / flammes.
module Textures
  module_function

  SKY_TOP     = [70, 118, 196].freeze  # bleu profond en haut
  SKY_HORIZON = [163, 194, 224].freeze # bleu pâle à l'horizon (= couleur du brouillard)
  SKY_W = 256
  SKY_H = 96
  SKY_HORIZON_ROW = 72 # ligne de l'horizon dans l'image (en dessous : couleur d'horizon)

  # Panorama du ciel (256 x 96), fait pour être enroulé sur un cylindre : la
  # gauche et la droite se raccordent. Dégradé + nuages pixel-art (bruit
  # fractal, ramené à 3 teintes), qui s'estompent vers l'horizon.
  def sky(seed)
    rng = Random.new(seed)
    c = Canvas.new(SKY_W, SKY_H)
    octaves = [[8, 4, 1.0], [16, 8, 0.5], [32, 16, 0.25], [64, 32, 0.125]].map do |gx, gy, amp|
      [gx, gy, amp, Array.new(gy + 1) { Array.new(gx) { rng.rand } }] # grille de valeurs (repliée en x)
    end
    norm = octaves.sum { |o| o[2] }
    smooth = ->(t) { t * t * (3 - 2 * t) }
    noise = lambda do |x, y|
      octaves.sum do |gx, gy, amp, grid|
        fx = x * gx / SKY_W.to_f
        fy = y * gy / SKY_HORIZON_ROW.to_f
        x0 = fx.floor
        y0 = [fy.floor, gy - 1].min
        tx = smooth.(fx - x0)
        ty = smooth.(fy - y0)
        a = grid[y0][x0 % gx]
        b = grid[y0][(x0 + 1) % gx]
        c2 = grid[y0 + 1][x0 % gx]
        d = grid[y0 + 1][(x0 + 1) % gx]
        amp * ((a * (1 - tx) + b * tx) * (1 - ty) + (c2 * (1 - tx) + d * tx) * ty)
      end / norm
    end

    SKY_H.times do |y|
      h = (y.to_f / SKY_HORIZON_ROW).clamp(0.0, 1.0) # 0 = haut, 1 = horizon
      base = SKY_TOP.zip(SKY_HORIZON).map { |t, z| (t + (z - t) * h**1.4).round }
      SKY_W.times do |x|
        col = base
        if y < SKY_HORIZON_ROW
          # plus de nuages vers le milieu du ciel, estompés près de l'horizon
          n = noise.(x, y) + 0.12 * Math.sin(Math::PI * h) - 0.1 * h**3
          col = if n > 0.66 then [244, 246, 250]
                elsif n > 0.6 then [214, 220, 232]
                elsif n > 0.56 then base.map { |v| (v * 0.9 + 18).round } # bord / ombre du nuage
                else base
                end
        end
        c.set(x, y, [*col, 255])
      end
    end
    c
  end

  # Bouffée de fumée ou de flamme (8 x 8) : disque irrégulier, plus clair
  # en haut à gauche, plus sombre en bas à droite.
  def puff(rgb, seed)
    rng = Random.new(seed * 31)
    c = Canvas.new(8, 8)
    8.times do |y|
      8.times do |x|
        dx = x - 3.5
        dy = y - 3.5
        next if dx * dx + dy * dy > 13.0 + rng.rand(-3.0..2.0)

        light = -(dx + dy) * 7
        c.set(x, y, shade([*rgb, 255], light.round))
      end
    end
    Gosu::Image.new(c, retro: true)
  end
end
