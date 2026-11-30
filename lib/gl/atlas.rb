require_relative "gl_util"
require_relative "glow"

# Une grande texture (1024 x 1024) qui regroupe toutes les petites images
# du monde (façades, toits, arbres, personnages...). Les images y sont rangées
# en "étagères" : de gauche à droite, puis on passe à la ligne.
# Avantage : une seule texture pour presque tout le monde -> peu de
# changements d'état, et le tampon de profondeur gère tous les recouvrements.
# Elle a une jumelle, la texture de lumière (voir Glow), rangée pareil.
class Atlas
  SIZE = 1024
  # Autour de chaque image, on recopie ses bords sur PAD pixels : vues de loin
  # (versions réduites de la texture), les images voisines ne se mélangent
  # pas. Les positions sont alignées sur des multiples de ALIGN.
  PAD = 4
  ALIGN = 4
  MAX_LEVEL = 2 # versions réduites utilisées : 1/2 et 1/4 (bordure suffisante)

  def initialize
    @pixels = "\0".b * (SIZE * SIZE * 4)
    @glow = "\0".b * (SIZE * SIZE * 4)
    @cache = {}.compare_by_identity # image -> coordonnées de texture
    @x = 0
    @y = 0
    @row_h = 0
    # Un petit carré blanc : pour les faces simplement colorées.
    white = Struct.new(:width, :height, :to_blob).new(2, 2, "\xFF".b * 16)
    @white = add(white)
  end

  # Coordonnées [u0, v0, u1, v1] de l'image (Gosu::Image ou objet qui
  # répond à width, height, to_blob), ajoutée si besoin.
  def add(img)
    @cache[img] ||= place(img)
  end

  # Centre du carré blanc (pour les faces colorées).
  def white
    u0, v0, u1, v1 = @white
    [(u0 + u1) / 2, (v0 + v1) / 2, (u0 + u1) / 2, (v0 + v1) / 2]
  end

  # Envoie l'atlas au GPU : [texture, texture de lumière], avec leurs mipmaps.
  def upload
    [@pixels, @glow].map { |px| GLUtil.mipmaps(GLUtil.texture(SIZE, SIZE, px), MAX_LEVEL) }
  end

  private

  def place(img)
    w = img.width
    h = img.height
    cw = align(w + 2 * PAD) # case réservée, bordures comprises
    ch = align(h + 2 * PAD)
    if @x + cw > SIZE # ligne suivante
      @x = 0
      @y += @row_h
      @row_h = 0
    end
    raise "Atlas plein" if @y + ch > SIZE

    ox = @x + PAD # coin de l'image dans l'atlas
    oy = @y + PAD
    blob = img.to_blob
    copy(@pixels, blob, ox, oy, w, h)
    copy(@glow, Glow.mask(blob), ox, oy, w, h)
    eps = 0.02 # léger retrait : on reste dans l'image
    rect = [(ox + eps) / SIZE.to_f, (oy + eps) / SIZE.to_f,
            (ox + w - eps) / SIZE.to_f, (oy + h - eps) / SIZE.to_f]
    @x += cw
    @row_h = [@row_h, ch].max
    rect
  end

  # Recopie l'image en (ox, oy), entourée de ses pixels de bord sur PAD pixels.
  def copy(dest, blob, ox, oy, w, h)
    (-PAD...h + PAD).each do |row|
      src = row.clamp(0, h - 1) # au-dessus / en dessous : on recopie la ligne du bord
      line = blob[src * w * 4, w * 4]
      line = line[0, 4] * PAD + line + line[-4, 4] * PAD # à gauche / à droite : le pixel du bord
      dest[((oy + row) * SIZE + ox - PAD) * 4, line.bytesize] = line
    end
  end

  def align(n) = (n + ALIGN - 1) / ALIGN * ALIGN
end
