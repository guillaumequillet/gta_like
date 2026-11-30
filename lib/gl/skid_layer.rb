require_relative "gl_util"
require_relative "shaders"

# Traces de pneus : de simples quadrilatères sombres au sol, dans un tampon
# "circulaire" sur le GPU (on n'envoie que les nouvelles traces).
class SkidLayer
  include OpenGL

  def initialize
    @prog = ShaderProgram.new(Shaders::SKID_VS, Shaders::SKID_FS)
    @vbo = GLUtil.vertex_buffer(Array.new(SkidMarks::MAX * 12, 0.0))
    @vao = GLUtil.vertex_array(@vbo, [[0, 2]])
    @sent = 0 # traces déjà envoyées
  end

  def draw(skids, matrix, lights)
    upload(skids)
    count = [skids.total, SkidMarks::MAX].min
    return if count.zero?

    glEnable(GL_BLEND)
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
    @prog.use
    @prog.matrix("u_camera", matrix)
    lights.apply(@prog)
    glBindVertexArray(@vao)
    glDrawArrays(GL_TRIANGLES, 0, count * 6)
    glDisable(GL_BLEND)
  end

  private

  def upload(skids)
    news = skids.since(@sent)
    @sent = skids.total
    return if news.empty?

    glBindBuffer(GL_ARRAY_BUFFER, @vbo)
    hw = SkidMarks::HALF_W
    news.each do |index, (x1, y1, x2, y2)|
      len = Math.hypot(x2 - x1, y2 - y1)
      next if len.zero?

      ox = -(y2 - y1) / len * hw
      oy = (x2 - x1) / len * hw
      data = [x1 - ox, y1 - oy, x1 + ox, y1 + oy, x2 + ox, y2 + oy,
              x1 - ox, y1 - oy, x2 + ox, y2 + oy, x2 - ox, y2 - oy].pack("f*")
      glBufferSubData(GL_ARRAY_BUFFER, (index % SkidMarks::MAX) * data.bytesize, data.bytesize, data)
    end
    glBindBuffer(GL_ARRAY_BUFFER, 0)
  end
end
