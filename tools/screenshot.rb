# Lance le jeu quelques images, fait une capture, puis quitte.
# Usage : ruby tools/screenshot.rb [chemin.png]
# (la capture est lue à la fin d'un dessin, puis enregistrée à l'image
# suivante : on attend qu'elle soit écrite avant de fermer)
require_relative "../lib/game"

class ScreenshotGame < Game
  def initialize(path)
    super()
    @path = path
    @frames = 0
  end

  def update
    super
    @frames += 1
    screenshot(@path) if @frames == 10
    return unless @frames > 10 && !screenshot_pending?

    puts "Capture : #{@path}"
    close!
  end
end

ScreenshotGame.new(ARGV[0] || "screenshots/test.png").show
