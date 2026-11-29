# Réglages globaux du jeu.
module Config
  WIDTH  = 1280
  HEIGHT = 720
  TITLE  = "GTA-like (Ruby/Gosu)"

  TILE        = 16 # taille d'une tuile en pixels "monde"
  PIXEL_SCALE = 3  # zoom de base : 1 pixel monde = 3x3 pixels écran

  # Hauteur de la caméra (pixels monde) au zoom de base : plus petit =
  # effet 3D des bâtiments plus prononcé.
  CAMERA_HEIGHT = 250.0

  BLOCKS_X = 6 # nombre de pâtés de maisons en largeur
  BLOCKS_Y = 6 # ... et en hauteur
end
