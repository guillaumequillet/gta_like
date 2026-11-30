# Pixels qui brillent dans le noir : fenêtres allumées, vitrines, ampoules,
# phares (jaune chaud), feux arrière (rouge très saturé), feux tricolores,
# flammes.
#
# (Le sol n'en a pas : la peinture des routes ne brille pas, elle est
# seulement éclairée.)
#
# Chaque texture a une "texture de lumière" jumelle, où ne restent que ces
# pixels (les autres sont noirs). Elle est réduite (mipmaps) comme l'image :
# de loin, une fenêtre allumée reste une petite tache de lumière, au lieu de
# s'éteindre quand ses pixels se mélangent à ceux du mur.
module Glow
  module_function

  def glows?(r, g, b)
    (r > 0.9 && g > 0.78 && b > 0.45 && b < 0.8) ||
      (r > 0.78 && g < 0.13 && b < 0.13) ||
      (r > 0.95 && g < 0.3) ||
      (r > 0.95 && g > 0.7 && b < 0.3) ||
      (g > 0.95 && r < 0.4)
  end

  # Pixels RGBA (chaîne binaire) -> même image avec seulement les pixels qui
  # brillent (couleur gardée), les autres en noir transparent.
  def mask(rgba)
    out = "\0".b * rgba.bytesize
    rgba.unpack("C*").each_slice(4).with_index do |(r, g, b, a), i|
      next if a < 128 || !glows?(r / 255.0, g / 255.0, b / 255.0)

      out.setbyte(i * 4, r)
      out.setbyte(i * 4 + 1, g)
      out.setbyte(i * 4 + 2, b)
      out.setbyte(i * 4 + 3, a)
    end
    out
  end
end
