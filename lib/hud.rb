require "gosu"
require_relative "config"
require_relative "minimap"
require_relative "compass"
require_relative "gps"
require_relative "input"

# Interface dessinée par-dessus le monde : heure, argent, minimap, boussole,
# objectif de la mission, vitesse et état du véhicule, messages, debug.
class Hud
  W = Config::WIDTH
  H = Config::HEIGHT
  KMH_PER_PX = 0.6 # conversion px/s -> km/h pour l'affichage
  BANNER_TIME = 4.0

  attr_accessor :show_minimap, :debug

  def initialize(city)
    @font = Gosu::Font.new(18)
    @big_font = Gosu::Font.new(32)
    @minimap = Minimap.new(city, @font)
    @compass = Compass.new(@font)
    @gps = Gps.new(city)
    @show_minimap = true
    @debug = true
    @banner = nil # [titre, sous-titre, couleur, temps restant]
  end

  # Grand message au milieu de l'écran (mission réussie...), quelques secondes.
  def show_banner(title, sub, color)
    @banner = [title, sub, color, BANNER_TIME]
  end

  def update(dt)
    return unless @banner

    @banner[3] -= dt
    @banner = nil if @banner[3] <= 0
  end

  def draw(game)
    player = game.player
    car = game.driving
    mission = game.mission
    route = mission.target && @gps.route(player.x, player.y, *mission.target)

    shadowed(@big_font, game.day.clock, W - 20 - @big_font.text_width(game.day.clock), 12)
    if @show_minimap
      @minimap.draw(player.x, player.y, car ? car.angle : player.angle,
                    game.cars, game.traffic, car, mission.target, route)
    end
    draw_mission(mission, route, game.money)
    draw_compass(game.camera, player, mission)
    if car
      text = "#{(car.speed.abs * KMH_PER_PX).round} km/h"
      shadowed(@big_font, text, W - 20 - @big_font.text_width(text), H - 50)
      draw_damage_bar(car)
    elsif game.car_to_enter
      centered(@font, "E : monter dans la voiture", H - 60)
    end
    draw_debug(game) if @debug
  end

  private

  # Objectif en bas (la voiture occupe le bas du centre de l'écran), argent
  # sous l'heure, et le message du moment.
  def draw_mission(mission, route, money)
    if (text = mission.objective)
      text = "#{text}  -  #{(Gps.length(route) / Config::TILE * 2).round} m" if route # case = 2 m
      centered(@font, text, H - 32)
    end
    cash = "#{money} $"
    shadowed(@big_font, cash, W - 20 - @big_font.text_width(cash), 52)
    return unless @banner

    title, sub, color, = @banner
    x = (W - @big_font.text_width(title) * 1.5) / 2
    @big_font.draw_text(title, x + 3, H / 3 + 3, 10, 1.5, 1.5, Gosu::Color::BLACK)
    @big_font.draw_text(title, x, H / 3, 10, 1.5, 1.5, color)
    centered(@big_font, sub, H / 3 + 56)
  end

  # Boussole en haut : direction de la caméra, et celle de l'objectif.
  def draw_compass(camera, player, mission)
    to = mission.target
    marks = to ? [[Gosu.angle(player.x, player.y, *to), mission.state == :fetch ? :car : :flag]] : []
    @compass.draw(camera.heading, marks)
  end

  # État du véhicule : barre au-dessus de la vitesse (verte -> rouge), et
  # alerte quand il brûle.
  def draw_damage_bar(car)
    w = 160
    x = W - 20 - w
    y = H - 66
    r = car.health_ratio
    Gosu.draw_rect(x - 2, y - 2, w + 4, 12, Gosu::Color::BLACK, 10)
    Gosu.draw_rect(x, y, w, 8, Gosu::Color.rgb(60, 20, 20), 10)
    color = Gosu::Color.rgb((255 * (1 - r)).round.clamp(60, 255), (200 * r).round.clamp(40, 200), 40)
    Gosu.draw_rect(x, y, (w * r).round, 8, color, 10)
    centered(@font, "Le véhicule brûle : sors vite !", H - 90) if car.burning?
  end

  def draw_debug(game)
    stick = Pad.right_stick_raw.map { |v| v.round(2) }.inspect
    rest = Pad.right_stick_rest.map { |v| v.round(2) }.inspect
    p = game.player
    lines = [
      "FPS #{Gosu.fps}   piétons #{game.crowd.peds.size}   renversés #{game.crowd.knocked}   " \
      "voitures #{game.cars.size} (IA #{game.traffic.drivers.size})",
      "Joueur #{p.x.round}, #{p.y.round}  angle #{p.angle.round}   " \
      "stick droit #{stick} (zéro #{rest})  caméra tournée #{game.camera.orbit.round}°",
      "A pied : ZQSD marcher, Maj courir, E monter",
      "En voiture : Z gaz, S frein/arrière, Q/D tourner, Espace frein à main, H klaxon, E descendre",
      "F6 : résolution   F7 : +1 heure   F2 : nouvelle mission   Tab : minimap   F3 : debug   F4 : son   " \
      "F12 : capture   Echap : quitter",
      "Manette : stick gauche, stick droit caméra, A courir, Y monter/descendre, RT/LT gaz/frein, " \
      "RB frein à main, LB klaxon"
    ]
    lines.each_with_index { |text, i| shadowed(@font, text, 10, 52 + i * 22) } # (sous la boussole)
  end

  def centered(font, text, y) = shadowed(font, text, (W - font.text_width(text)) / 2, y)

  def shadowed(font, text, x, y)
    font.draw_text(text, x + 2, y + 2, 10, 1, 1, Gosu::Color::BLACK)
    font.draw_text(text, x, y, 10, 1, 1, Gosu::Color::WHITE)
  end
end
