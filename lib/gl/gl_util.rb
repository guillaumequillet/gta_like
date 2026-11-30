require "opengl"
require_relative "../geom"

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

  # Caméra "poursuite" : perspective classique, l'œil en eye regarde target.
  # Attention : notre monde a x à droite, y vers le BAS (sud) et z vers le
  # haut ; on construit donc les axes de la caméra dans le bon sens pour
  # que l'est reste à droite de l'écran.
  def chase_matrix(eye, target, fovy, aspect, near, far)
    up = [0.0, 0.0, 1.0]
    f = Geom.normalize(Geom.sub(target, eye))
    s = Geom.normalize(Geom.cross(up, f)) # droite de l'écran
    u = Geom.cross(f, s)                  # haut de l'écran
    view = [
      [s[0], s[1], s[2], -Geom.dot(s, eye)],
      [u[0], u[1], u[2], -Geom.dot(u, eye)],
      [-f[0], -f[1], -f[2], Geom.dot(f, eye)],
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
    rows.transpose.flatten.pack("f*")
  end

  # Versions réduites d'une texture (mipmaps) : au loin, le sol ne scintille
  # plus. De près, c'est toujours l'image d'origine qui sert.
  # Filtrage anisotrope : les textures vues très en biais (le sol au loin)
  # gardent leurs détails, au lieu de se fondre en gris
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

# Un programme GLSL, avec ses uniformes retrouvés par leur nom.
# (Un uniforme absent du programme est simplement ignoré par OpenGL.)
class ShaderProgram
  include OpenGL

  def initialize(vertex_src, fragment_src)
    @id = GLUtil.program(vertex_src, fragment_src)
    @locations = {}
  end

  def use = glUseProgram(@id)

  def location(name) = @locations[name] ||= glGetUniformLocation(@id, name)

  def int(name, value) = glUniform1i(location(name), value)
  def matrix(name, packed) = glUniformMatrix4fv(location(name), 1, GL_FALSE, packed)

  def float(name, *v)
    loc = location(name)
    case v.size
    when 1 then glUniform1f(loc, v[0])
    when 2 then glUniform2f(loc, v[0], v[1])
    when 3 then glUniform3f(loc, v[0], v[1], v[2])
    end
  end

  # Tableau de vec4 : floats = [x, y, z, w, x, y, z, w, ...]
  def vec4s(name, floats)
    glUniform4fv(location(name), floats.size / 4, floats.pack("f*")) unless floats.empty?
  end
end
