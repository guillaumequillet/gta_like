# Lance le jeu quelques images, fait une capture, puis quitte.
# Usage : ruby tools/screenshot.rb [chemin.png]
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
    return unless @frames == 10

    puts "Capture : #{screenshot(@path)}"
    close!
  end
end

ScreenshotGame.new(ARGV[0] || "screenshots/test.png").show
