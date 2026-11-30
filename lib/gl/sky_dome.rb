require_relative "gl_util"
require_relative "shaders"

# Ciel : un cylindre (48 côtés) + un couvercle, centrés sur l'œil, avec la
# texture du panorama enroulée autour. L'horizon de l'image tombe à la
# hauteur de l'œil.
class SkyDome
  include OpenGL

  RADIUS = 700.0 # rayon du cylindre (avant la distance d'affichage)
  SEGMENTS = 48

  def initialize
    @prog = ShaderProgram.new(Shaders::SKY_VS, Shaders::SKY_FS)
    @tex = GLUtil.texture(Textures::SKY_W, Textures::SKY_H, Textures.sky(77).to_blob)
    glBindTexture(GL_TEXTURE_2D, @tex)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT) # le tour du ciel se raccorde
    glBindTexture(GL_TEXTURE_2D, 0)
    verts = vertices
    @count = verts.size / 5
    @vao = GLUtil.vertex_array(GLUtil.vertex_buffer(verts), [[0, 3], [1, 2]])
  end

  def draw(matrix, eye, lights)
    glDisable(GL_DEPTH_TEST)
    @prog.use
    @prog.matrix("u_camera", matrix)
    @prog.float("u_eye", *eye)
    @prog.float("u_tint", *lights.sky_tint)
    @prog.float("u_night", lights.night)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D, @tex)
    glBindVertexArray(@vao)
    glDrawArrays(GL_TRIANGLES, 0, @count)
  end

  private

  # Sommets : x, y, z (relatifs à l'œil), u, v.
  def vertices
    r = RADIUS
    horizon = Textures::SKY_HORIZON_ROW / Textures::SKY_H.to_f # 0,75
    top = r * 0.75          # hauteur du haut du cylindre (au-dessus de l'œil)
    bottom = -top * (1 - horizon) / horizon # sous l'horizon
    p = ->(a, z) { [r * Math.cos(a), r * Math.sin(a), z] }
    verts = []
    SEGMENTS.times do |k|
      a0 = 2 * Math::PI * k / SEGMENTS
      a1 = 2 * Math::PI * (k + 1) / SEGMENTS
      u0 = k.to_f / SEGMENTS
      u1 = (k + 1).to_f / SEGMENTS
      verts.push(*p.(a0, top), u0, 0.0, *p.(a1, top), u1, 0.0, *p.(a1, bottom), u1, 1.0,
                 *p.(a0, top), u0, 0.0, *p.(a1, bottom), u1, 1.0, *p.(a0, bottom), u0, 1.0)
      # couvercle : un triangle vers le centre, couleur du haut du ciel
      verts.push(0.0, 0.0, top, u0, 0.01, *p.(a0, top), u0, 0.01, *p.(a1, top), u1, 0.01)
    end
    verts
  end
end
