require "opengl"

OpenGL.load_lib

# Petits outils OpenGL (via la gem opengl-bindings), utilisés à l'intérieur
# des blocs Gosu.gl { ... } : shaders, textures, framebuffer, matrices.
module GLUtil
  include OpenGL
  extend OpenGL

  module_function

  # --------------------------------------------------------------- shaders

  def compile(type, src)
    sh = glCreateShader(type)
    glShaderSource(sh, 1, [src].pack("p"), [src.bytesize].pack("i"))
    glCompileShader(sh)
    ok = " " * 4
    glGetShaderiv(sh, GL_COMPILE_STATUS, ok)
    unless ok.unpack1("i") == GL_TRUE
      log = " " * 2048
      glGetShaderInfoLog(sh, 2048, nil, log)
      raise "Erreur de shader :\n#{log.strip}"
    end
    sh
  end

  def program(vertex_src, fragment_src)
    prog = glCreateProgram
    vs = compile(GL_VERTEX_SHADER, vertex_src)
    fs = compile(GL_FRAGMENT_SHADER, fragment_src)
    glAttachShader(prog, vs)
    glAttachShader(prog, fs)
    glLinkProgram(prog)
    ok = " " * 4
    glGetProgramiv(prog, GL_LINK_STATUS, ok)
    unless ok.unpack1("i") == GL_TRUE
      log = " " * 2048
      glGetProgramInfoLog(prog, 2048, nil, log)
      raise "Erreur d'édition de liens :\n#{log.strip}"
    end
    glDeleteShader(vs)
    glDeleteShader(fs)
    prog
  end

  def uniform(prog, name) = glGetUniformLocation(prog, name)

  # -------------------------------------------------------------- objets

  def gen(fn)
    buf = " " * 4
    send(fn, 1, buf)
    buf.unpack1("L")
  end

  # Texture RGBA, pixels nets (GL_NEAREST) : pixel-art.
  def texture(width, height, rgba = nil)
    tex = gen(:glGenTextures)
    glBindTexture(GL_TEXTURE_2D, tex)
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, rgba)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    glBindTexture(GL_TEXTURE_2D, 0)
    tex
  end

  # Tampon de sommets statique (floats).
  def vertex_buffer(floats)
    vbo = gen(:glGenBuffers)
    data = floats.pack("f*")
    glBindBuffer(GL_ARRAY_BUFFER, vbo)
    glBufferData(GL_ARRAY_BUFFER, data.bytesize, data, GL_STATIC_DRAW)
    glBindBuffer(GL_ARRAY_BUFFER, 0)
    vbo
  end

  # Décrit les attributs d'un VBO entrelacé : layout = [[location, nb de floats], ...]
  def vertex_array(vbo, layout)
    vao = gen(:glGenVertexArrays)
    glBindVertexArray(vao)
    glBindBuffer(GL_ARRAY_BUFFER, vbo)
    stride = layout.sum { |_, n| n } * 4
    offset = 0
    layout.each do |loc, n|
      glEnableVertexAttribArray(loc)
      glVertexAttribPointer(loc, n, GL_FLOAT, GL_FALSE, stride, offset)
      offset += n * 4
    end
    glBindVertexArray(0)
    glBindBuffer(GL_ARRAY_BUFFER, 0)
    vao
  end

  def get_int(name)
    buf = " " * 16
    glGetIntegerv(name, buf)
    buf.unpack("l*")
  end

  # --------------------------------------------------------------- matrices

  # Matrice de la caméra verticale (colonne par colonne, pour GLSL).
  # Même projection que l'ancien rendu 2D : un point à la hauteur h est vu à
  #   centre + (point - centre) * D / (D - h)
  # (cx, cy) : centre visé, d : hauteur de la caméra,
  # hw, hh : demi-largeur / demi-hauteur visibles au sol (pixels monde).
  def camera_matrix(cx, cy, d, hw, hh)
    near = 1.0
    far = d + 40.0
    b = -2.0 / (d * (1.0 / near - 1.0 / far))
    a = 1.0 / d - b / far
    # lignes de la matrice (x, y, z, w du résultat)
    rows = [
      [1.0 / hw, 0.0, 0.0, -cx / hw],
      [0.0, -1.0 / hh, 0.0, cy / hh],  # y du monde vers le bas = haut de l'écran inversé
      [0.0, 0.0, -a, a * d + b],      # profondeur : plus c'est haut, plus c'est proche
      [0.0, 0.0, -1.0 / d, 1.0]       # w = (D - h) / D : la perspective
    ]
    rows.transpose.flatten # colonne par colonne
  end

  # Caméra "poursuite" : perspective classique, l'œil en eye regarde target.
  # Attention : notre monde a x à droite, y vers le BAS (sud) et z vers le
  # haut ; on construit donc les axes de la caméra dans le bon sens pour
  # que l'est reste à droite de l'écran.
  def chase_matrix(eye, target, fovy, aspect, near, far)
    up = [0.0, 0.0, 1.0]
    f = norm(sub(target, eye))
    s = norm(cross(up, f)) # droite de l'écran
    u = cross(f, s)        # haut de l'écran
    view = [
      [s[0], s[1], s[2], -dot(s, eye)],
      [u[0], u[1], u[2], -dot(u, eye)],
      [-f[0], -f[1], -f[2], dot(f, eye)],
      [0.0, 0.0, 0.0, 1.0]
    ]
    t = 1.0 / Math.tan(fovy * Math::PI / 360)
    proj = [
      [t / aspect, 0.0, 0.0, 0.0],
      [0.0, t, 0.0, 0.0],
      [0.0, 0.0, (far + near) / (near - far), 2 * far * near / (near - far)],
      [0.0, 0.0, -1.0, 0.0]
    ]
    rows = proj.map { |r| (0..3).map { |j| (0..3).sum { |k| r[k] * view[k][j] } } }
    rows.transpose.flatten
  end

  def sub(a, b) = [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
  def dot(a, b) = a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
  def cross(a, b) = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]

  def norm(a)
    l = Math.sqrt(dot(a, a))
    [a[0] / l, a[1] / l, a[2] / l]
  end

  # Versions réduites d'une texture (mipmaps) : au loin, le sol ne scintille
  # plus. De près (vue de dessus), c'est toujours l'image d'origine qui sert.
  # Filtrage anisotrope : les textures vues très en biais (le sol au loin,
  # en vue poursuite) gardent leurs détails, au lieu de se fondre en gris
  # (sinon les lignes de la route "apparaissent" en s'approchant).
  MAX_ANISOTROPY = 0x84FE # GL_TEXTURE_MAX_ANISOTROPY (OpenGL 4.6)

  # max_level : nombre de versions réduites autorisées (nil = toutes).
  def mipmaps(tex, max_level = nil)
    glBindTexture(GL_TEXTURE_2D, tex)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAX_LEVEL, max_level) if max_level
    glGenerateMipmap(GL_TEXTURE_2D)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST_MIPMAP_LINEAR)
    glTexParameterf(GL_TEXTURE_2D, MAX_ANISOTROPY, 16.0)
    glBindTexture(GL_TEXTURE_2D, 0)
    tex
  end
end
