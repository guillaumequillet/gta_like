require "gosu"
require_relative "gl/gl_util"

# Capture d'écran (F12, ou depuis un script de test), à inclure dans la
# fenêtre du jeu.
#
# L'image est lue à la fin d'un dessin (OpenGL ne peut pas servir dans
# Gosu.render), puis enregistrée au début de l'image suivante :
#   draw   -> capture_frame (si une capture est demandée)
#   update -> save_capture
module ScreenCapture
  # OpenGL lit l'image de bas en haut : on remet les lignes dans l'ordre.
  Pixels = Struct.new(:columns, :rows, :to_blob)

  def screenshot(path = nil)
    Dir.mkdir("screenshots") unless Dir.exist?("screenshots")
    @shot_request = path || "screenshots/shot_#{Time.now.strftime('%Y%m%d_%H%M%S')}.png"
  end

  # Une capture est-elle en attente ? (utile aux scripts de test)
  def screenshot_pending? = !@shot_request.nil? || !@shot_pixels.nil?

  private

  # Lit l'image affichée (après tous les dessins : z très élevé).
  def capture_frame
    return unless @shot_request

    path = @shot_request
    @shot_request = nil
    Gosu.gl(1_000_000) do
      vp = GLUtil.get_int(OpenGL::GL_VIEWPORT)
      w = vp[2]
      h = vp[3]
      buf = "\0".b * (w * h * 4)
      GLUtil.glPixelStorei(OpenGL::GL_PACK_ALIGNMENT, 1)
      GLUtil.glReadPixels(0, 0, w, h, OpenGL::GL_RGBA, OpenGL::GL_UNSIGNED_BYTE, buf)
      @shot_pixels = [path, w, h, buf]
    end
  end

  def save_capture
    return unless @shot_pixels

    path, w, h, buf = @shot_pixels
    @shot_pixels = nil
    flipped = (0...h).map { |y| buf.byteslice((h - 1 - y) * w * 4, w * 4) }.join
    Gosu::Image.new(Pixels.new(w, h, flipped)).save(path)
  end
end
