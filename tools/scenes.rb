# Captures de scènes reproductibles, pour vérifier qu'une modification (un
# refactoring...) ne change pas l'image : le temps est simulé (16 ms par
# image) et les touches sont jouées par le script.
#
#   ruby tools/scenes.rb screenshots/avant           -> capture toutes les scènes
#   ruby tools/scenes.rb screenshots/avant screenshots/apres -> compare deux séries
#
# Les vraies touches et la manette sont ignorées ; le texte de debug est
# masqué (il affiche les FPS, qui varient).
require "rbconfig"
require "fileutils"

SCENES = %w[day night drive nightdrive walk].freeze
FRAMES = 180

if ARGV[0] == "--scene" # (sous-processus : une scène par fenêtre)
  require_relative "../lib/game"

  $fake_ms = 0
  $held = []
  module Gosu
    def self.milliseconds = $fake_ms
    def self.button_down?(id) = $held.include?(id)
    def self.axis(_id) = 0.0
  end

  class SceneGame < Game
    def initialize(scene, path)
      super()
      @scene = scene
      @path = path
      @n = 0
      press(Gosu::KB_F3) # sans le debug
    end

    def button_down(_id); end # les vraies touches sont ignorées

    def update
      $fake_ms += 16
      @n += 1
      play_scene
      super
      screenshot(@path) if @n == FRAMES
      close! if @n > FRAMES && !screenshot_pending?
    end

    private

    # Touche jouée par le script.
    def press(id) = Game.instance_method(:button_down).bind_call(self, id)

    def play_scene
      night = @scene.start_with?("night")
      press(Gosu::KB_F7) if night && @n.between?(1, 11) # 10 h -> 21 h
      if @scene.end_with?("drive")
        if @n == 2 # on monte dans la voiture garée la plus proche
          c = cars.first
          player.place(c.x - 16, c.y)
          press(Gosu::KB_E)
        end
        $held = @n.between?(5, night ? 100 : 150) ? [Gosu::KB_W] : []
        $held << Gosu::KB_D if !night && @n.between?(60, 90)
      elsif @scene == "walk"
        $held = @n.between?(5, 120) ? [Gosu::KB_W, Gosu::KB_A] : []
      end
    end
  end

  SceneGame.new(ARGV[1], ARGV[2]).show
  exit
end

def capture(dir)
  FileUtils.mkdir_p(dir)
  SCENES.each do |s|
    path = File.join(dir, "#{s}.png")
    system(RbConfig.ruby, __FILE__, "--scene", s, path, exception: true)
    puts "#{path}"
  end
end

def compare(dir_a, dir_b)
  require "gosu"
  SCENES.each do |s|
    a = Gosu::Image.new(File.join(dir_a, "#{s}.png")).to_blob
    b = Gosu::Image.new(File.join(dir_b, "#{s}.png")).to_blob
    diff = (0...a.bytesize / 4).count { |i| a.byteslice(i * 4, 4) != b.byteslice(i * 4, 4) }
    puts format("%-11s %s", s, diff.zero? ? "identique" : "#{diff} pixels différents")
  end
end

abort "usage : ruby tools/scenes.rb <dossier> [dossier à comparer]" if ARGV.empty?
if ARGV.size == 1
  capture(ARGV[0])
else
  compare(ARGV[0], ARGV[1])
end
