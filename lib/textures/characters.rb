# Personnages : joueur et piétons (debout, de 8 points de vue, et au sol).
module Textures
  module_function

  # Palette du personnage joueur (réutilisable pour les piétons plus tard).
  PLAYER_LOOK = {
    hair:  [60, 40, 28, 255],
    skin:  [224, 172, 130, 255],
    shirt: [200, 60, 50, 255],
    pants: [50, 60, 90, 255],
    shoes: [30, 30, 30, 255]
  }.freeze

  SKINS  = [[236, 192, 160], [224, 172, 130], [198, 140, 100], [150, 100, 70], [110, 72, 50]].freeze
  HAIRS  = [[30, 24, 20], [60, 40, 28], [110, 70, 36], [196, 164, 90], [150, 150, 150], [140, 50, 30]].freeze
  SHIRTS = [[60, 110, 180], [230, 230, 220], [70, 140, 80], [230, 190, 60], [120, 70, 150],
            [40, 40, 44], [220, 120, 40], [100, 170, 190], [180, 60, 110], [150, 150, 140]].freeze
  PANTS  = [[50, 60, 90], [40, 40, 44], [110, 90, 70], [90, 90, 96], [70, 90, 60], [140, 120, 90]].freeze

  # Apparence de piéton tirée au hasard.
  def random_look(rng)
    {
      hair:  [*HAIRS.sample(random: rng), 255],
      skin:  [*SKINS.sample(random: rng), 255],
      shirt: [*SHIRTS.sample(random: rng), 255],
      pants: [*PANTS.sample(random: rng), 255],
      shoes: [30, 30, 30, 255]
    }
  end

  # Personnage étendu au sol (vu de dessus), tête vers le HAUT.
  def character_down(look)
    c = Canvas.new(Config::TILE, Config::TILE)
    fill_ellipse(c, 7.5, 2.8, 2.4, 2.4, look[:hair])                 # tête
    c.set(7, 4, look[:skin]); c.set(8, 4, look[:skin])               # visage
    (5..10).each { |x| (5..10).each { |y| c.set(x, y, look[:shirt]) } } # torse
    [[2, 4], [11, 13]].each do |x0, x1| # bras écartés
      (x0..x1).each { |x| c.set(x, 6, look[:shirt]); c.set(x, 7, look[:shirt]) }
    end
    c.set(2, 5, look[:skin]); c.set(13, 8, look[:skin])              # mains
    [[5, 6], [9, 10]].each { |x0, x1| (x0..x1).each { |x| (11..13).each { |y| c.set(x, y, look[:pants]) } } }
    [5, 6, 9, 10].each { |x| c.set(x, 14, look[:shoes]) }
    outline(c, [20, 16, 16, 255])
    c.to_image
  end

  PERSON_W = 12
  PERSON_H = 15

  # Planche d'un personnage vu de côté :
  # { [angle de vue, foulée] => image } avec
  #   angle de vue 0 = de face, 1 = trois-quarts avant, 2 = profil (tourné vers
  #   la droite de l'image), 3 = trois-quarts arrière, 4 = de dos
  #   (les vues 5, 6, 7 sont les vues 3, 2, 1 retournées en miroir)
  #   foulée -1, 0, 1 : jambes / bras dans le cycle de marche.
  def person_sheet(look)
    (0..4).to_a.product([-1, 0, 1]).to_h do |view, stride|
      [[view, stride], Gosu::Image.new(person(look, view, stride), retro: true)]
    end
  end

  # Un personnage debout, style chibi : grosse tête (8 x 7), petit corps.
  # 12 x 15 pixels (1 pixel = 1 pixel du monde), contour compris.
  def person(look, view, stride)
    c = Canvas.new(PERSON_W, PERSON_H)
    hair = look[:hair]
    skin = look[:skin]
    shirt = look[:shirt]
    pants = look[:pants]
    shoes = look[:shoes]
    eye = [30, 26, 24, 255]
    rect = ->(x0, y0, x1, y1, col) { (x0..x1).each { |x| (y0..y1).each { |y| c.set(x, y, col) } } }

    if view == 2 # ---------------------------------------- profil (vers la droite)
      # jambes courtes : l'une vers l'avant, l'autre vers l'arrière
      [-stride, stride].each_with_index do |s, i|
        col = i.zero? ? shade(pants, -18) : pants # jambe du fond plus sombre
        rect.(5 + s, 11, 6 + s, 12, col)
        rect.(5 + s, 13, 7 + s, 13, i.zero? ? shade(shoes, -10) : shoes)
      end
      rect.(4, 8, 7, 10, shirt)                    # torse
      # bras (côté visible), balancé à l'opposé de la jambe avant
      ax = 6 - stride
      rect.(ax, 8, ax, 9, shade(shirt, -14))
      c.set(ax, 10, skin)
      # tête : cheveux derrière et dessus, visage tourné à droite
      rect.(3, 1, 9, 7, skin)
      rect.(3, 1, 9, 2, hair)
      rect.(3, 3, 5, 6, hair)
      c.set(9, 3, hair)                            # mèche sur le front
      rect.(8, 4, 8, 5, eye)                       # grand œil
      c.set(3, 7, [0, 0, 0, 0])                    # nuque arrondie
    else
      front = view <= 1 # on voit le visage
      # jambes courtes : la jambe "avant" descend d'un pixel de plus
      [[4, stride], [6, -stride]].each do |x, s|
        bottom = 12 + s
        rect.(x, 11, x + 1, bottom, pants)
        rect.(x, bottom + 1, x + 1, bottom + 1, shoes)
      end
      rect.(3, 8, 8, 10, shirt)                    # torse
      rect.(3, 10, 8, 10, shade(pants, -10))       # ceinture
      # bras : balancement opposé aux jambes
      [[2, -stride], [9, stride]].each do |x, s|
        rect.(x, 8, x, 9 + [s, 0].min, shade(shirt, -10))
        c.set(x, 10 + [s, 0].min, skin)            # main
      end
      # grosse tête
      rect.(2, 1, 9, 7, hair)
      [[2, 1], [9, 1], [2, 7], [9, 7]].each { |x, y| c.set(x, y, [0, 0, 0, 0]) } # coins arrondis
      if front
        if view.zero?
          rect.(3, 3, 8, 7, skin)
          rect.(4, 3, 7, 3, hair)                  # frange
          rect.(4, 4, 4, 5, eye)                   # grands yeux
          rect.(7, 4, 7, 5, eye)
        else # trois-quarts avant : visage décalé vers la droite
          rect.(5, 3, 9, 7, skin)
          rect.(6, 3, 8, 3, hair)
          rect.(6, 4, 6, 5, eye)
          rect.(8, 4, 8, 5, eye)
          c.set(9, 7, [0, 0, 0, 0])
        end
      elsif view == 3
        rect.(9, 4, 9, 5, skin)                    # trois-quarts arrière : oreille
      end
    end
    outline(c, [20, 16, 16, 255])
    c
  end

  # Ombre douce sous les personnages.
  def shadow
    c = Canvas.new(Config::TILE, Config::TILE)
    fill_ellipse(c, 7.5, 7.5, 7.0, 7.0, [0, 0, 0, 70]) # ronde
    c.to_image
  end
end
