require_relative "gl_util"
require_relative "car_model"
require_relative "world_mesh"

# Rendu de tout le monde du jeu en OpenGL (Gosu ne dessine plus que l'interface).
#
# Le monde est dessiné en perspective (caméra poursuite) dans une image basse
# résolution (FBO, 640 x 360 par défaut), agrandie ensuite sans lissage :
# de gros pixels nets.
#
# Ordre de dessin d'une image :
#   1. sol (tuiles) puis traces de pneus
#   2. ce qui est posé au sol et transparent : ombres, corps, poteaux tombés
#   3. tout ce qui est opaque, avec le tampon de profondeur (aucun tri !) :
#      bâtiments, mobilier, personnages, têtes de feux, voitures
#   4. ombres des équipements sur les toits
class GLWorld
  include OpenGL

  # Taille maximale de l'image basse résolution (la plus fine ; on n'en
  # utilise qu'une partie avec de plus gros pixels).
  MAX_W = (Config::WIDTH / Camera::CHASE_PIXELS.min).ceil
  MAX_H = (Config::HEIGHT / Camera::CHASE_PIXELS.min).ceil

  # ------------------------------------------------------------- shaders

  GROUND_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec3 a_pos;
    layout(location = 1) in vec3 a_uv; // u, v dans la tuile + numéro de la tuile
    uniform mat4 u_camera;
    out vec3 v_uv;
    out vec3 v_world;
    void main() {
      v_uv = a_uv;
      v_world = a_pos;
      gl_Position = u_camera * vec4(a_pos, 1.0);
    }
  GLSL

  GROUND_FS = <<~GLSL
    #version 330 core
    in vec3 v_uv;
    in vec3 v_world;
    uniform sampler2DArray u_tex; // une couche par tuile : aucun mélange entre tuiles
    uniform vec3 u_eye;       // position de l'œil
    uniform vec2 u_fog;       // début / fin du brouillard
    uniform vec3 u_fog_color; // couleur du ciel à l'horizon
    float fog(vec3 w) { return clamp((distance(w, u_eye) - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0); }
    uniform float u_near; // ce qui frôle la caméra n'est pas dessiné
    void near_cut() { if (distance(v_world, u_eye) < u_near) discard; }
    uniform vec3 u_ambient;      // lumière du jour (couleur, selon l'heure)
    uniform float u_night;       // 0 = jour, 1 = nuit
    uniform int u_lamp_count;
    uniform vec4 u_lamps[24];    // lampadaires : x, y, z, rayon
    uniform int u_spot_count;
    uniform vec4 u_spot_pos[12]; // phares : x, y, z, portée
    uniform vec4 u_spot_dir[12]; // phares : direction, cosinus du demi-angle
    const vec3 LAMP_COLOR = vec3(1.0, 0.82, 0.5);
    const vec3 HEAD_COLOR = vec3(1.0, 0.95, 0.78);
    // Lumières de la nuit : lampadaires et phares, en paliers (pixel-art).
    vec3 night_lights(vec3 w) {
      if (u_night < 0.01) return vec3(0.0);
      vec3 sum = vec3(0.0);
      for (int i = 0; i < u_lamp_count; i++) {
        float d = distance(w, u_lamps[i].xyz);
        if (d < u_lamps[i].w) {
          float f = 1.0 - d / u_lamps[i].w;
          sum += LAMP_COLOR * (ceil(f * f * 4.0) / 4.0) * 0.9; // paliers sur l'intensité
        }
      }
      for (int i = 0; i < u_spot_count; i++) {
        vec3 d = w - u_spot_pos[i].xyz;
        float dist = length(d);
        if (dist < u_spot_pos[i].w && dist > 0.001) {
          float c = dot(d / dist, u_spot_dir[i].xyz);
          if (c > u_spot_dir[i].w) {
            float f = (1.0 - dist / u_spot_pos[i].w) * smoothstep(u_spot_dir[i].w, u_spot_dir[i].w + 0.08, c);
            sum += HEAD_COLOR * (ceil(f * 4.0) / 4.0) * 0.8;
          }
        }
      }
      return min(sum, vec3(1.0)) * u_night; // plafonné : jamais "fluo"
    }
    // Pixels qui brillent dans le noir : fenêtres allumées, vitrines, ampoules,
    // phares (jaune chaud), feux arrière (rouge très saturé), feux tricolores.
    bool glows(vec3 c) {
      return (c.r > 0.9 && c.g > 0.78 && c.b > 0.45 && c.b < 0.8) ||
             (c.r > 0.78 && c.g < 0.13 && c.b < 0.13) ||
             (c.r > 0.95 && c.g < 0.3) ||
             (c.r > 0.95 && c.g > 0.7 && c.b < 0.3) ||
             (c.g > 0.95 && c.r < 0.4);
    }
    // base : couleur de la texture ; shaded : avec l'orientation de la face.
    vec3 lit(vec3 base, vec3 shaded) {
      vec3 col = shaded * u_ambient + base * night_lights(v_world);
      if (glows(base)) col = max(col, base * mix(1.0, 1.1, u_night));
      return col;
    }
    out vec4 o_color;
    void main() {
      near_cut();
      vec4 c = texture(u_tex, v_uv);
      if (c.a < 0.5) discard; // pixels transparents des calques (bordures, marquages)
      o_color = vec4(mix(lit(c.rgb, c.rgb), u_fog_color, fog(v_world)), 1.0);
    }
  GLSL

  # Le reste du monde : texture x couleur du sommet, éclairage selon la normale.
  # u_mode 0 : opaque (pixels transparents jetés), éclairé
  # u_mode 1 : transparent (ombres...), sans éclairage
  WORLD_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec3 a_pos;
    layout(location = 1) in vec2 a_uv;
    layout(location = 2) in vec3 a_normal;
    layout(location = 3) in vec4 a_color;
    uniform mat4 u_camera;
    out vec2 v_uv;
    out vec3 v_normal;
    out vec4 v_color;
    out vec3 v_world;
    void main() {
      v_uv = a_uv;
      v_normal = a_normal;
      v_color = a_color;
      v_world = a_pos;
      gl_Position = u_camera * vec4(a_pos, 1.0);
    }
  GLSL

  WORLD_FS = <<~GLSL
    #version 330 core
    in vec2 v_uv;
    in vec3 v_normal;
    in vec4 v_color;
    in vec3 v_world;
    uniform sampler2D u_tex;
    uniform int u_mode;
    uniform vec3 u_eye;       // position de l'œil
    uniform vec2 u_fog;       // début / fin du brouillard
    uniform vec3 u_fog_color; // couleur du ciel à l'horizon
    float fog(vec3 w) { return clamp((distance(w, u_eye) - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0); }
    uniform float u_near; // ce qui frôle la caméra n'est pas dessiné
    void near_cut() { if (distance(v_world, u_eye) < u_near) discard; }
    uniform vec3 u_ambient;      // lumière du jour (couleur, selon l'heure)
    uniform float u_night;       // 0 = jour, 1 = nuit
    uniform int u_lamp_count;
    uniform vec4 u_lamps[24];    // lampadaires : x, y, z, rayon
    uniform int u_spot_count;
    uniform vec4 u_spot_pos[12]; // phares : x, y, z, portée
    uniform vec4 u_spot_dir[12]; // phares : direction, cosinus du demi-angle
    const vec3 LAMP_COLOR = vec3(1.0, 0.82, 0.5);
    const vec3 HEAD_COLOR = vec3(1.0, 0.95, 0.78);
    // Lumières de la nuit : lampadaires et phares, en paliers (pixel-art).
    vec3 night_lights(vec3 w) {
      if (u_night < 0.01) return vec3(0.0);
      vec3 sum = vec3(0.0);
      for (int i = 0; i < u_lamp_count; i++) {
        float d = distance(w, u_lamps[i].xyz);
        if (d < u_lamps[i].w) {
          float f = 1.0 - d / u_lamps[i].w;
          sum += LAMP_COLOR * (ceil(f * f * 4.0) / 4.0) * 0.9; // paliers sur l'intensité
        }
      }
      for (int i = 0; i < u_spot_count; i++) {
        vec3 d = w - u_spot_pos[i].xyz;
        float dist = length(d);
        if (dist < u_spot_pos[i].w && dist > 0.001) {
          float c = dot(d / dist, u_spot_dir[i].xyz);
          if (c > u_spot_dir[i].w) {
            float f = (1.0 - dist / u_spot_pos[i].w) * smoothstep(u_spot_dir[i].w, u_spot_dir[i].w + 0.08, c);
            sum += HEAD_COLOR * (ceil(f * 4.0) / 4.0) * 0.8;
          }
        }
      }
      return min(sum, vec3(1.0)) * u_night; // plafonné : jamais "fluo"
    }
    // Pixels qui brillent dans le noir : fenêtres allumées, vitrines, ampoules,
    // phares (jaune chaud), feux arrière (rouge très saturé), feux tricolores.
    bool glows(vec3 c) {
      return (c.r > 0.9 && c.g > 0.78 && c.b > 0.45 && c.b < 0.8) ||
             (c.r > 0.78 && c.g < 0.13 && c.b < 0.13) ||
             (c.r > 0.95 && c.g < 0.3) ||
             (c.r > 0.95 && c.g > 0.7 && c.b < 0.3) ||
             (c.g > 0.95 && c.r < 0.4);
    }
    // base : couleur de la texture ; shaded : avec l'orientation de la face.
    vec3 lit(vec3 base, vec3 shaded) {
      vec3 col = shaded * u_ambient + base * night_lights(v_world);
      if (glows(base)) col = max(col, base * mix(1.0, 1.1, u_night));
      return col;
    }
    out vec4 o_color;
    const vec3 LIGHT = normalize(vec3(-0.5, -0.7, 0.5)); // lumière du haut-gauche
    void main() {
      if (u_mode == 0) near_cut();
      vec4 c = texture(u_tex, v_uv) * v_color;
      float f = fog(v_world);
      if (u_mode == 1) {
        bool shadow = max(c.r, max(c.g, c.b)) < 0.05;
        vec3 col = shadow ? c.rgb : lit(c.rgb, c.rgb);
        float a = shadow ? c.a * (1.0 - 0.7 * u_night) : c.a;
        o_color = vec4(col, a * (1.0 - f));
        return;
      }
      if (c.a < 0.5) discard;
      // toits ~0,98, façades nord ~1, ouest ~0,98, sud ~0,67, est ~0,72
      float light = min(0.85 + 0.25 * dot(normalize(v_normal), LIGHT), 1.0);
      o_color = vec4(mix(lit(c.rgb, c.rgb * light), u_fog_color, f), 1.0);
    }
  GLSL

  # Voitures 3D : le modèle (repère de la voiture) est tourné et placé par le
  # shader ; éclairage selon l'orientation de chaque face.
  CAR_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec3 a_pos;
    layout(location = 1) in vec3 a_uv; // u*q, v*q, q (trapèzes sans pli)
    layout(location = 2) in vec3 a_normal;
    layout(location = 3) in vec4 a_wheel; // centre de la roue + 0 caisse / 1 arrière / 2 avant
    uniform vec2 u_wheels;               // rotation des roues, braquage (radians)
    uniform mat4 u_camera;
    uniform vec3 u_car;    // x, y, angle (radians, 0 = vers le haut)
    uniform vec2 u_shift;  // décalage au sol (ombre)
    out vec3 v_uv;
    out vec3 v_normal;
    out vec3 v_world;
    // Tourne v autour de l'essieu (axe x) puis, pour les roues avant, braque
    // (rotation autour de l'axe vertical), le tout autour du centre de la roue.
    vec3 wheel(vec3 v, bool point) {
      if (a_wheel.w < 0.5) return v;
      vec3 p = point ? v - a_wheel.xyz : v;
      float s = -u_wheels.x; // en avançant, le haut de la roue part vers l'avant
      p = vec3(p.x, p.y * cos(s) - p.z * sin(s), p.y * sin(s) + p.z * cos(s));
      if (a_wheel.w > 1.5) {
        float b = u_wheels.y;
        p = vec3(p.x * cos(b) + p.y * sin(b), -p.x * sin(b) + p.y * cos(b), p.z);
      }
      return point ? p + a_wheel.xyz : p;
    }
    void main() {
      vec3 pos = wheel(a_pos, true);
      vec3 nrm = wheel(a_normal, false);
      vec2 f = vec2(sin(u_car.z), -cos(u_car.z)); // avant
      vec2 r = vec2(cos(u_car.z), sin(u_car.z));  // droite
      vec2 xy = u_car.xy + r * pos.x + f * pos.y + u_shift;
      v_uv = a_uv;
      v_normal = vec3(r * nrm.x + f * nrm.y, nrm.z);
      v_world = vec3(xy, pos.z);
      gl_Position = u_camera * vec4(xy, pos.z, 1.0);
    }
  GLSL

  CAR_FS = <<~GLSL
    #version 330 core
    in vec3 v_uv;
    in vec3 v_normal;
    in vec3 v_world;
    uniform sampler2D u_tex;
    uniform int u_shadow;
    uniform vec3 u_eye;       // position de l'œil
    uniform vec2 u_fog;       // début / fin du brouillard
    uniform vec3 u_fog_color; // couleur du ciel à l'horizon
    float fog(vec3 w) { return clamp((distance(w, u_eye) - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0); }
    uniform float u_near; // ce qui frôle la caméra n'est pas dessiné
    void near_cut() { if (distance(v_world, u_eye) < u_near) discard; }
    uniform vec3 u_ambient;      // lumière du jour (couleur, selon l'heure)
    uniform float u_night;       // 0 = jour, 1 = nuit
    uniform int u_lamp_count;
    uniform vec4 u_lamps[24];    // lampadaires : x, y, z, rayon
    uniform int u_spot_count;
    uniform vec4 u_spot_pos[12]; // phares : x, y, z, portée
    uniform vec4 u_spot_dir[12]; // phares : direction, cosinus du demi-angle
    const vec3 LAMP_COLOR = vec3(1.0, 0.82, 0.5);
    const vec3 HEAD_COLOR = vec3(1.0, 0.95, 0.78);
    // Lumières de la nuit : lampadaires et phares, en paliers (pixel-art).
    vec3 night_lights(vec3 w) {
      if (u_night < 0.01) return vec3(0.0);
      vec3 sum = vec3(0.0);
      for (int i = 0; i < u_lamp_count; i++) {
        float d = distance(w, u_lamps[i].xyz);
        if (d < u_lamps[i].w) {
          float f = 1.0 - d / u_lamps[i].w;
          sum += LAMP_COLOR * (ceil(f * f * 4.0) / 4.0) * 0.9; // paliers sur l'intensité
        }
      }
      for (int i = 0; i < u_spot_count; i++) {
        vec3 d = w - u_spot_pos[i].xyz;
        float dist = length(d);
        if (dist < u_spot_pos[i].w && dist > 0.001) {
          float c = dot(d / dist, u_spot_dir[i].xyz);
          if (c > u_spot_dir[i].w) {
            float f = (1.0 - dist / u_spot_pos[i].w) * smoothstep(u_spot_dir[i].w, u_spot_dir[i].w + 0.08, c);
            sum += HEAD_COLOR * (ceil(f * 4.0) / 4.0) * 0.8;
          }
        }
      }
      return min(sum, vec3(1.0)) * u_night; // plafonné : jamais "fluo"
    }
    // Pixels qui brillent dans le noir : fenêtres allumées, vitrines, ampoules,
    // phares (jaune chaud), feux arrière (rouge très saturé), feux tricolores.
    bool glows(vec3 c) {
      return (c.r > 0.9 && c.g > 0.78 && c.b > 0.45 && c.b < 0.8) ||
             (c.r > 0.78 && c.g < 0.13 && c.b < 0.13) ||
             (c.r > 0.95 && c.g < 0.3) ||
             (c.r > 0.95 && c.g > 0.7 && c.b < 0.3) ||
             (c.g > 0.95 && c.r < 0.4);
    }
    // base : couleur de la texture ; shaded : avec l'orientation de la face.
    vec3 lit(vec3 base, vec3 shaded) {
      vec3 col = shaded * u_ambient + base * night_lights(v_world);
      if (glows(base)) col = max(col, base * mix(1.0, 1.1, u_night));
      return col;
    }
    out vec4 o_color;
    const vec3 LIGHT = normalize(vec3(-0.45, -0.6, 0.85)); // du haut-gauche
    void main() {
      float f = fog(v_world);
      if (u_shadow == 1) { o_color = vec4(0.0, 0.0, 0.0, 0.35 * (1.0 - f) * (1.0 - 0.7 * u_night)); return; }
      near_cut();
      vec4 c = texture(u_tex, v_uv.xy / v_uv.z);
      if (c.a < 0.5) discard;
      float light = 0.5 + 0.5 * max(dot(normalize(v_normal), LIGHT), 0.0);
      o_color = vec4(mix(lit(c.rgb, c.rgb * light), u_fog_color, f), 1.0);
    }
  GLSL

  # Traces de pneus : simples quadrilatères sombres au sol.
  SKID_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec2 a_pos;
    uniform mat4 u_camera;
    out vec3 v_world;
    void main() {
      v_world = vec3(a_pos, 0.0);
      gl_Position = u_camera * vec4(a_pos, 0.0, 1.0);
    }
  GLSL

  SKID_FS = <<~GLSL
    #version 330 core
    in vec3 v_world;
    uniform vec3 u_eye;       // position de l'œil
    uniform vec2 u_fog;       // début / fin du brouillard
    uniform vec3 u_fog_color; // couleur du ciel à l'horizon
    float fog(vec3 w) { return clamp((distance(w, u_eye) - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0); }
    out vec4 o_color;
    void main() { o_color = vec4(0.07, 0.07, 0.08, 0.43 * (1.0 - fog(v_world))); }
  GLSL

  # Ciel : un grand cylindre centré sur l'œil, qui le suit.
  SKY_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec3 a_pos; // relatif à l'œil
    layout(location = 1) in vec2 a_uv;
    uniform mat4 u_camera;
    uniform vec3 u_eye;
    out vec2 v_uv;
    void main() {
      v_uv = a_uv;
      gl_Position = u_camera * vec4(a_pos + u_eye, 1.0);
    }
  GLSL

  SKY_FS = <<~GLSL
    #version 330 core
    in vec2 v_uv;
    uniform sampler2D u_tex;
    uniform vec3 u_tint;  // teinte du ciel selon l'heure
    uniform float u_night;
    out vec4 o_color;
    void main() {
      vec3 c = texture(u_tex, v_uv).rgb * u_tint;
      // étoiles : quelques pixels blancs au hasard, en haut du ciel, la nuit
      if (u_night > 0.0 && v_uv.y < 0.7) {
        vec2 g = floor(v_uv * vec2(1024.0, 288.0));
        float h = fract(sin(dot(g, vec2(12.9898, 78.233))) * 43758.5453);
        if (h > 0.996) c = mix(c, vec3(1.0), u_night * (1.0 - v_uv.y / 0.7));
      }
      o_color = vec4(c, 1.0);
    }
  GLSL

  BLIT_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec2 a_pos;
    layout(location = 1) in vec2 a_uv;
    uniform vec2 u_scale;  // taille de l'image agrandie / taille de l'écran
    uniform vec2 u_offset; // décalage sous-pixel (coordonnées normalisées)
    uniform vec2 u_uv;     // partie utilisée de l'image basse résolution
    out vec2 v_uv;
    void main() {
      v_uv = a_uv * u_uv;
      gl_Position = vec4(a_pos * u_scale + u_offset, 0.0, 1.0);
    }
  GLSL

  BLIT_FS = <<~GLSL
    #version 330 core
    in vec2 v_uv;
    uniform sampler2D u_tex;
    out vec4 o_color;
    void main() { o_color = texture(u_tex, v_uv); }
  GLSL

  WORLD_LAYOUT = [[0, 3], [1, 2], [2, 3], [3, 4]].freeze

  def initialize(city, tilemap, buildings, scenery, crowd, player)
    @city = city
    @tilemap = tilemap
    @buildings = buildings
    @scenery = scenery
    @crowd = crowd
    @player = player
    @ready = false
  end

  # À appeler dans Game#draw, avant l'interface Gosu.
  # show_player : le joueur est à pied (sinon il est dans sa voiture).
  # day : le cycle jour / nuit (lumière ambiante, ciel, lumières de la nuit).
  attr_writer :particles # fumée et flammes (Particles)
  attr_writer :mission   # repères de la mission en cours (Mission)

  def draw(camera, cars, skids, show_player, day)
    Gosu.gl(-100) do
      setup unless @ready
      prepare_lights(camera, cars, day)
      render(camera, cars, skids, show_player)
    end
  end

  private

  # ------------------------------------------------------------- création

  # couleur du brouillard = celle de l'horizon du ciel (le sol s'y fond)
  SKY = Textures::SKY_HORIZON.map { |v| v / 255.0 }.freeze
  SKY_RADIUS = 700.0 # rayon du cylindre du ciel (avant la distance d'affichage)
  FOG_START = 0.8   # le brouillard commence à 80 % de la distance d'affichage
  NEAR_CUT = 6.0    # on ne dessine pas ce qui est à moins de 6 px de l'œil (voiture qui frôle la caméra)

  MAX_LAMPS = 24
  MAX_SPOTS = 12
  LAMP_RADIUS = 62.0  # portée de la lumière d'un lampadaire
  HEAD_RANGE = 120.0  # portée des phares
  HEAD_CONE = 0.82    # cosinus du demi-angle du faisceau des phares

  # Lumières de l'image : ambiance de l'heure, lampadaires et phares les plus
  # proches de la caméra (les shaders n'en traitent qu'un nombre limité).
  def prepare_lights(camera, cars, day)
    night = day.night
    tint = day.sky_tint
    @sky_tint = tint
    @fog_color = SKY.zip(tint).map { |a, b| a * b }
    cx = camera.x
    cy = camera.y
    lamps = []
    spots_p = []
    spots_d = []
    if night > 0.01
      # voitures en feu : elles éclairent autour d'elles
      cars.select(&:burning?).first(4).each { |c| lamps.push(c.x, c.y, 12.0, 70.0) }
      @lamp_heads ||= @scenery.items.select { |it| it.is_a?(Scenery::Lamp) }
      near = @lamp_heads.reject(&:fallen).filter_map do |l|
        hx = l.x + l.dx * Scenery::ARM_LEN
        hy = l.y + l.dy * Scenery::ARM_LEN
        d = Math.hypot(hx - cx, hy - cy)
        [d, hx, hy] if d < 500
      end
      near.sort_by!(&:first)
      near.first(MAX_LAMPS - lamps.size / 4).each { |_, hx, hy| lamps.push(hx, hy, Scenery::POLE_H - 4, LAMP_RADIUS) }

      lit_cars = cars.filter_map { |c| !c.wrecked? && (d = Math.hypot(c.x - cx, c.y - cy)) < 400 ? [d, c] : nil }
      lit_cars.sort_by!(&:first)
      lit_cars.first(MAX_SPOTS).each do |_, c|
        a = c.angle * Math::PI / 180
        fx = Math.sin(a)
        fy = -Math.cos(a)
        spots_p.push(c.x + fx * c.length / 2, c.y + fy * c.length / 2, 6.0, HEAD_RANGE)
        n = Math.sqrt(fx * fx + fy * fy + 0.12**2)
        spots_d.push(fx / n, fy / n, -0.12 / n, HEAD_CONE)
      end
    end
    @light = { ambient: day.ambient, night: night, lamps: lamps, spot_pos: spots_p, spot_dir: spots_d }
  end

  # Uniformes du brouillard, communs à tous les programmes.
  def fog_uniforms(prog)
    @fog_uni ||= {}
    @fog_uni[prog] = %w[u_eye u_fog u_fog_color u_near u_ambient u_night u_lamp_count u_lamps
                        u_spot_count u_spot_pos u_spot_dir].map { |n| GLUtil.uniform(prog, n) }
  end

  def set_fog(prog)
    eye, fog = @fog_now
    loc_eye, loc_fog, loc_color, loc_near, loc_amb, loc_night, loc_lc, loc_lamps, loc_sc, loc_sp, loc_sd = @fog_uni[prog]
    glUniform3f(loc_eye, *eye)
    glUniform2f(loc_fog, *fog)
    glUniform3f(loc_color, *@fog_color)
    glUniform1f(loc_near, @near_now) if loc_near >= 0
    return if loc_amb.negative? # (traces de pneus : pas d'éclairage)

    glUniform3f(loc_amb, *@light[:ambient])
    glUniform1f(loc_night, @light[:night])
    glUniform1i(loc_lc, @light[:lamps].size / 4)
    glUniform4fv(loc_lamps, @light[:lamps].size / 4, @light[:lamps].pack("f*")) unless @light[:lamps].empty?
    glUniform1i(loc_sc, @light[:spot_pos].size / 4)
    return if @light[:spot_pos].empty?

    glUniform4fv(loc_sp, @light[:spot_pos].size / 4, @light[:spot_pos].pack("f*"))
    glUniform4fv(loc_sd, @light[:spot_dir].size / 4, @light[:spot_dir].pack("f*"))
  end

  # Création des objets OpenGL (il faut que le contexte de Gosu soit actif).
  def setup
    @ground_prog = GLUtil.program(GROUND_VS, GROUND_FS)
    @u_camera = GLUtil.uniform(@ground_prog, "u_camera")
    @blit_prog = GLUtil.program(BLIT_VS, BLIT_FS)
    @u_offset = GLUtil.uniform(@blit_prog, "u_offset")
    @u_scale = GLUtil.uniform(@blit_prog, "u_scale")
    @u_uv = GLUtil.uniform(@blit_prog, "u_uv")
    build_ground
    build_world
    build_cars
    build_skids
    build_sky
    build_fbo
    build_blit_quad
    [@ground_prog, @world_prog, @car_prog, @skid_prog].each { |p| fog_uniforms(p) }
    @ready = true
  end

  # Toutes les tuiles différentes du sol, chacune dans sa propre couche d'un
  # "tableau de textures" : vues de loin (versions réduites), elles ne se
  # mélangent jamais avec leurs voisines (pas de liserés aux jointures).
  # Puis un maillage unique pour toute la carte (envoyé une fois au GPU).
  def build_ground
    t = Config::TILE
    layers = {}.compare_by_identity # image Gosu -> numéro de couche
    @tilemap.each_ground_layer { |_, _, img| layers[img] ||= layers.size }
    data = layers.keys.map(&:to_blob).join
    @ground_tex = GLUtil.gen(:glGenTextures)
    glBindTexture(GL_TEXTURE_2D_ARRAY, @ground_tex)
    glTexImage3D(GL_TEXTURE_2D_ARRAY, 0, GL_RGBA8, t, t, layers.size, 0, GL_RGBA, GL_UNSIGNED_BYTE, data)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_MAG_FILTER, GL_NEAREST)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_MIN_FILTER, GL_NEAREST_MIPMAP_LINEAR)
    glTexParameterf(GL_TEXTURE_2D_ARRAY, GLUtil::MAX_ANISOTROPY, 16.0)
    glGenerateMipmap(GL_TEXTURE_2D_ARRAY)
    glBindTexture(GL_TEXTURE_2D_ARRAY, 0)

    verts = []
    @tilemap.each_ground_layer do |tx, ty, img|
      n = layers[img]
      x0 = tx * t
      y0 = ty * t
      x1 = x0 + t
      y1 = y0 + t
      verts.push(x0, y0, 0, 0, 0, n, x1, y0, 0, 1, 0, n, x1, y1, 0, 1, 1, n,
                 x0, y0, 0, 0, 0, n, x1, y1, 0, 1, 1, n, x0, y1, 0, 0, 1, n)
    end
    @ground_count = verts.size / 6
    @ground_vbo = GLUtil.vertex_buffer(verts)
    @ground_vao = GLUtil.vertex_array(@ground_vbo, [[0, 3], [1, 3]])
  end

  # Bâtiments + mobilier : géométrie fixe, envoyée une fois. Les images qui
  # servent à chaque image (personnages, feux) vont aussi dans l'atlas.
  def build_world
    @world_prog = GLUtil.program(WORLD_VS, WORLD_FS)
    @u_world_camera = GLUtil.uniform(@world_prog, "u_camera")
    @u_world_mode = GLUtil.uniform(@world_prog, "u_mode")

    @atlas = Atlas.new
    (@crowd.images + @player.images).each { |img| @atlas.add(img) }
    @scenery.sprite_images.each { |img| @atlas.add(img) }
    Particles.all_images.each { |img| @atlas.add(img) }

    @world = WorldMesh.new(@atlas, @buildings, @scenery, @city)
    @static = {
      opaque: static_buffer(@world.opaque),
      ground: static_buffer(@world.ground_alpha),
      roof: static_buffer(@world.roof_alpha)
    }
    @world_tex = GLUtil.mipmaps(@atlas.upload, Atlas::MAX_LEVEL)
    @fallen_seen = 0

    @dyn_vbo = GLUtil.gen(:glGenBuffers)
    @dyn_vao = GLUtil.vertex_array(@dyn_vbo, WORLD_LAYOUT)
  end

  def static_buffer(mesh)
    vbo = GLUtil.vertex_buffer(mesh.data.empty? ? [0.0] * Mesh::FLOATS : mesh.data)
    { vbo: vbo, vao: GLUtil.vertex_array(vbo, WORLD_LAYOUT), count: mesh.count }
  end

  def build_cars
    @car_prog = GLUtil.program(CAR_VS, CAR_FS)
    @u_car_camera = GLUtil.uniform(@car_prog, "u_camera")
    @u_car = GLUtil.uniform(@car_prog, "u_car")
    @u_car_shift = GLUtil.uniform(@car_prog, "u_shift")
    @u_car_shadow = GLUtil.uniform(@car_prog, "u_shadow")
    @u_car_wheels = GLUtil.uniform(@car_prog, "u_wheels")
    # un modèle par type de véhicule (les zones de texture ne dépendent pas de la couleur)
    _, car_zones = Textures.car_atlas(Textures::CAR_COLORS[0], Car::WIDTH, Car::LENGTH)
    _, van_zones = Textures.van_atlas(Textures::VAN_COLORS[0])
    @models = {
      car: vehicle_model(CarModel.vertices(car_zones)),
      van: vehicle_model(CarModel.van_vertices(van_zones))
    }
    @car_textures = {} # [type, couleur] -> texture (créée à la demande)
  end

  def vehicle_model(verts)
    vbo = GLUtil.vertex_buffer(verts)
    { vao: GLUtil.vertex_array(vbo, [[0, 3], [1, 3], [2, 3], [3, 4]]), count: verts.size / CarModel::FLOATS }
  end

  def car_texture(car)
    @car_textures[[car.kind, car.color]] ||= begin
      canvas, = if car.kind == :van then Textures.van_atlas(car.color)
                else Textures.car_atlas(car.color, Car::WIDTH, Car::LENGTH)
                end
      GLUtil.mipmaps(GLUtil.texture(Textures::CAR_ATLAS, Textures::CAR_ATLAS, canvas.to_blob), 1)
    end
  end

  # Tampon "circulaire" des traces : on n'envoie au GPU que les nouvelles.
  def build_skids
    @skid_prog = GLUtil.program(SKID_VS, SKID_FS)
    @u_skid_camera = GLUtil.uniform(@skid_prog, "u_camera")
    @skid_vbo = GLUtil.vertex_buffer(Array.new(SkidMarks::MAX * 12, 0.0))
    @skid_vao = GLUtil.vertex_array(@skid_vbo, [[0, 2]])
    @skid_sent = 0
  end

  # Cylindre du ciel (48 côtés) + couvercle, texture du panorama enroulée.
  # L'horizon de l'image tombe à la hauteur de l'œil.
  def build_sky
    @sky_prog = GLUtil.program(SKY_VS, SKY_FS)
    @u_sky_camera = GLUtil.uniform(@sky_prog, "u_camera")
    @u_sky_eye = GLUtil.uniform(@sky_prog, "u_eye")
    @u_sky_tint = GLUtil.uniform(@sky_prog, "u_tint")
    @u_sky_night = GLUtil.uniform(@sky_prog, "u_night")
    canvas = Textures.sky(77)
    @sky_tex = GLUtil.texture(Textures::SKY_W, Textures::SKY_H, canvas.to_blob)
    glBindTexture(GL_TEXTURE_2D, @sky_tex)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT) # le tour du ciel se raccorde
    glBindTexture(GL_TEXTURE_2D, 0)

    r = SKY_RADIUS
    horizon = Textures::SKY_HORIZON_ROW / Textures::SKY_H.to_f # 0,75
    top = r * 0.75          # hauteur du haut du cylindre (au-dessus de l'œil)
    bottom = -top * (1 - horizon) / horizon # sous l'horizon
    seg = 48
    verts = []
    seg.times do |k|
      a0 = 2 * Math::PI * k / seg
      a1 = 2 * Math::PI * (k + 1) / seg
      u0 = k.to_f / seg
      u1 = (k + 1).to_f / seg
      p = ->(a, z) { [r * Math.cos(a), r * Math.sin(a), z] }
      verts.push(*p.(a0, top), u0, 0.0, *p.(a1, top), u1, 0.0, *p.(a1, bottom), u1, 1.0,
                 *p.(a0, top), u0, 0.0, *p.(a1, bottom), u1, 1.0, *p.(a0, bottom), u0, 1.0)
      # couvercle : un triangle vers le centre, couleur du haut du ciel
      verts.push(0.0, 0.0, top, u0, 0.01, *p.(a0, top), u0, 0.01, *p.(a1, top), u1, 0.01)
    end
    @sky_count = verts.size / 5
    vbo = GLUtil.vertex_buffer(verts)
    @sky_vao = GLUtil.vertex_array(vbo, [[0, 3], [1, 2]])
  end

  def draw_sky(matrix, eye)
    glDisable(GL_DEPTH_TEST)
    glUseProgram(@sky_prog)
    glUniformMatrix4fv(@u_sky_camera, 1, GL_FALSE, matrix)
    glUniform3f(@u_sky_eye, *eye)
    glUniform3f(@u_sky_tint, *@sky_tint)
    glUniform1f(@u_sky_night, @light[:night])
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D, @sky_tex)
    glBindVertexArray(@sky_vao)
    glDrawArrays(GL_TRIANGLES, 0, @sky_count)
  end

  # Image basse résolution + tampon de profondeur.
  def build_fbo
    @fbo_tex = GLUtil.texture(MAX_W, MAX_H)
    @depth = GLUtil.gen(:glGenRenderbuffers)
    glBindRenderbuffer(GL_RENDERBUFFER, @depth)
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, MAX_W, MAX_H)
    glBindRenderbuffer(GL_RENDERBUFFER, 0)
    @fbo = GLUtil.gen(:glGenFramebuffers)
    glBindFramebuffer(GL_FRAMEBUFFER, @fbo)
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, @fbo_tex, 0)
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, @depth)
    status = glCheckFramebufferStatus(GL_FRAMEBUFFER)
    glBindFramebuffer(GL_FRAMEBUFFER, 0)
    raise "Framebuffer incomplet (#{status})" unless status == GL_FRAMEBUFFER_COMPLETE
  end

  # Un simple carré (-1..1), mis à l'échelle et décalé par le shader.
  def build_blit_quad
    @blit_vbo = GLUtil.vertex_buffer([-1, -1, 0, 0, 1, -1, 1, 0, 1, 1, 1, 1,
                                      -1, -1, 0, 0, 1, 1, 1, 1, -1, 1, 0, 1])
    @blit_vao = GLUtil.vertex_array(@blit_vbo, [[0, 2], [1, 2]])
  end

  # ----------------------------------------------------------------- dessin

  def render(camera, cars, skids, show_player)
    prev_fbo = GLUtil.get_int(GL_DRAW_FRAMEBUFFER_BINDING)[0]
    viewport = GLUtil.get_int(GL_VIEWPORT)[0, 4]
    glPushAttrib(GL_ALL_ATTRIB_BITS)

    zoom = camera.chase_pixel # taille d'un gros pixel à l'écran
    bw = (Config::WIDTH / zoom).ceil
    bh = (Config::HEIGHT / zoom).ceil
    glBindFramebuffer(GL_FRAMEBUFFER, @fbo)
    glViewport(0, 0, bw, bh)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_BLEND)
    glDisable(GL_CULL_FACE)
    glDepthMask(GL_TRUE)
    glClearColor(*@fog_color, 1.0) # le ciel
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT)

    # perspective classique, brouillard vers l'horizon
    matrix = GLUtil.chase_matrix(camera.eye, camera.target, Camera::CHASE_FOV, bw.to_f / bh,
                                 2.0, Camera::VIEW_DIST + 60).pack("f*")
    @fog_now = [camera.eye, [Camera::VIEW_DIST * FOG_START, Camera::VIEW_DIST]]
    @near_now = NEAR_CUT
    shown_cars = visible(cars, camera, 60)
    remove_fallen_from_static
    dyn_ground, dyn_opaque = dynamic_meshes(camera)
    add_people(dyn_ground, dyn_opaque, camera, show_player)

    # 0. Le ciel, en fond.
    draw_sky(matrix, camera.eye)

    # 1. Sol puis traces de pneus (dans l'ordre, sans profondeur).
    glDisable(GL_DEPTH_TEST)
    glUseProgram(@ground_prog)
    glUniformMatrix4fv(@u_camera, 1, GL_FALSE, matrix)
    set_fog(@ground_prog)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D_ARRAY, @ground_tex)
    glBindVertexArray(@ground_vao)
    glDrawArrays(GL_TRIANGLES, 0, @ground_count)
    glBindTexture(GL_TEXTURE_2D_ARRAY, 0)
    draw_skids(skids, matrix)

    # 2. Au sol, transparent : ombres, corps, poteaux tombés.
    glEnable(GL_BLEND)
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
    use_world(matrix, 1)
    draw_static(:ground)
    draw_dynamic(dyn_ground)
    draw_car_shadows(shown_cars, matrix)
    glDisable(GL_BLEND)

    # 3. Opaque, avec le tampon de profondeur : plus besoin de trier.
    glEnable(GL_DEPTH_TEST)
    glDepthFunc(GL_LEQUAL)
    use_world(matrix, 0)
    # bâtiments et mobilier fixe : jamais découpés près de la caméra (sinon
    # on verrait à travers un mur tout proche)
    near_loc = @fog_uni[@world_prog][3]
    glUniform1f(near_loc, 0.0)
    draw_static(:opaque)
    glUniform1f(near_loc, @near_now)
    draw_dynamic(dyn_opaque)
    draw_car_bodies(shown_cars, matrix)

    # 4. Ombres des équipements sur les toits (testées, mais n'écrivent pas
    #    la profondeur).
    glEnable(GL_BLEND)
    glDepthMask(GL_FALSE)
    use_world(matrix, 1)
    draw_static(:roof)
    glDepthMask(GL_TRUE)
    glDisable(GL_BLEND)
    glDisable(GL_DEPTH_TEST)

    # 5. On agrandit l'image dans la fenêtre (x zoom), sans lissage.
    glBindFramebuffer(GL_FRAMEBUFFER, prev_fbo)
    glViewport(*viewport)
    glUseProgram(@blit_prog)
    glUniform2f(@u_offset, 0.0, 0.0)
    glUniform2f(@u_scale, bw * zoom / Config::WIDTH, bh * zoom / Config::HEIGHT)
    glUniform2f(@u_uv, bw.to_f / MAX_W, bh.to_f / MAX_H)
    glBindTexture(GL_TEXTURE_2D, @fbo_tex)
    glBindVertexArray(@blit_vao)
    glDrawArrays(GL_TRIANGLES, 0, 6)
  ensure
    # On rend à Gosu un état OpenGL propre.
    glBindVertexArray(0)
    glUseProgram(0)
    glBindTexture(GL_TEXTURE_2D, 0)
    glDepthMask(GL_TRUE)
    glBindFramebuffer(GL_FRAMEBUFFER, prev_fbo) if prev_fbo
    glPopAttrib
  end

  def visible(list, camera, margin)
    x0, y0, x1, y1 = camera.visible_rect
    list.select { |o| o.x > x0 - margin && o.x < x1 + margin && o.y > y0 - margin && o.y < y1 + margin }
  end

  def use_world(matrix, mode)
    glUseProgram(@world_prog)
    glUniformMatrix4fv(@u_world_camera, 1, GL_FALSE, matrix)
    glUniform1i(@u_world_mode, mode)
    set_fog(@world_prog)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D, @world_tex)
  end

  def draw_static(key)
    buf = @static[key]
    return if buf[:count].zero?

    glBindVertexArray(buf[:vao])
    glDrawArrays(GL_TRIANGLES, 0, buf[:count])
  end

  # Maillage reconstruit à chaque image (petit : seulement ce qui bouge).
  def draw_dynamic(mesh)
    return if mesh.empty?

    data = mesh.data.pack("f*")
    glBindBuffer(GL_ARRAY_BUFFER, @dyn_vbo)
    glBufferData(GL_ARRAY_BUFFER, data.bytesize, data, GL_STREAM_DRAW)
    glBindBuffer(GL_ARRAY_BUFFER, 0)
    glBindVertexArray(@dyn_vao)
    glDrawArrays(GL_TRIANGLES, 0, mesh.count)
  end

  # Un poteau vient d'être arraché : on efface ses triangles de la géométrie
  # fixe (ils deviennent des triangles vides) ; il sera dessiné couché.
  def remove_fallen_from_static
    list = @scenery.fallen_list
    while @fallen_seen < list.size
      item = list[@fallen_seen]
      @fallen_seen += 1
      ranges = @world.ranges[item] or next
      { opaque: ranges[:opaque], ground: ranges[:ground] }.each do |key, (first, count)|
        next if count.zero?

        zeros = ("\0".b * (count * Mesh::FLOATS * 4))
        glBindBuffer(GL_ARRAY_BUFFER, @static[key][:vbo])
        glBufferSubData(GL_ARRAY_BUFFER, first * Mesh::FLOATS * 4, zeros.bytesize, zeros)
      end
      glBindBuffer(GL_ARRAY_BUFFER, 0)
    end
  end

  # Ce qui change d'une image à l'autre (ou suit la caméra) : arbres en
  # images, têtes des feux, poteaux arrachés. Renvoie [au sol (transparent), opaque].
  def dynamic_meshes(camera)
    ground = Mesh.new
    opaque = Mesh.new
    right, up, = facing_axes(camera)
    visible(@scenery.items, camera, 40).each do |it|
      case it
      when Scenery::Tree
        s = it.scale
        # caméra dans le feuillage : on ne le dessine pas (il boucherait la vue)
        next if Math.hypot(it.x - camera.eye[0], it.y - camera.eye[1]) < 26 * s

        opaque.standing([it.x, it.y, 0.0], Textures::TREE_W * s, Textures::TREE_H * s, right, up,
                        @atlas.add(it.sprite))
      when Scenery::Sign
        add_falling_sign(opaque, it) if it.fallen
      when Scenery::Lamp, Scenery::Light
        if !it.fallen
          add_light_head(opaque, it) if it.is_a?(Scenery::Light)
        elsif it.fall_t < Scenery::FALL_TIME
          add_falling(opaque, it) # en train de basculer
        else
          add_fallen(ground, it)  # couché au sol
        end
      end
    end
    add_particles(opaque, right, up)
    add_mission_marks(ground, opaque)
    [ground, opaque]
  end

  MARK_COLOR = [1.0, 0.84, 0.16, 1.0].freeze  # jaune (brille aussi la nuit)
  ZONE_FILL  = [1.0, 0.84, 0.16, 0.28].freeze
  ZONE_EDGE  = [1.0, 0.84, 0.16, 0.85].freeze

  # Mission : flèche jaune qui flotte au-dessus de l'objectif, zone de
  # livraison peinte au sol.
  def add_mission_marks(ground, opaque)
    return unless @mission&.active?

    bob = Math.sin(Gosu.milliseconds / 250.0) * 2.5
    tx, ty = @mission.target
    add_mark_arrow(opaque, tx, ty, (@mission.state == :fetch ? 26.0 : 34.0) + bob)
    return unless @mission.state == :deliver

    z = @mission.zone
    w = @atlas.white
    ground.flat(z.x - z.hw, z.y - z.hh, z.x + z.hw, z.y + z.hh, 0.12, w, ZONE_FILL)
    e = 2.0 # bordure
    [[z.x - z.hw, z.y - z.hh, z.x + z.hw, z.y - z.hh + e], [z.x - z.hw, z.y + z.hh - e, z.x + z.hw, z.y + z.hh],
     [z.x - z.hw, z.y - z.hh, z.x - z.hw + e, z.y + z.hh], [z.x + z.hw - e, z.y - z.hh, z.x + z.hw, z.y + z.hh]]
      .each { |x0, y0, x1, y1| ground.flat(x0, y0, x1, y1, 0.14, w, ZONE_EDGE) }
  end

  # Pyramide renversée (pointe en bas, en z), qui tourne doucement.
  def add_mark_arrow(mesh, x, y, z)
    w = @atlas.white
    r = 5.0
    h = 9.0
    a0 = Gosu.milliseconds / 600.0
    base = (0..3).map { |k| a = a0 + k * Math::PI / 2; [x + Math.cos(a) * r, y + Math.sin(a) * r, z + h] }
    tip = [x, y, z]
    4.times do |k|
      p, q = base[k], base[(k + 1) % 4]
      n = cross([q[0] - p[0], q[1] - p[1], 0.0], [tip[0] - p[0], tip[1] - p[1], tip[2] - p[2]])
      n = normalize(n)
      out = [(p[0] + q[0]) / 2 - x, (p[1] + q[1]) / 2 - y] # vers l'extérieur de la flèche
      n = n.map(&:-@) if n[0] * out[0] + n[1] * out[1] < 0
      mesh.quad(p, q, tip, tip, w, n, MARK_COLOR)
    end
    mesh.quad(base[0], base[1], base[2], base[3], w, Mesh::UP, MARK_COLOR)
  end

  # Fumée et flammes : petites images face à la caméra.
  def add_particles(mesh, right, up)
    return unless @particles

    @particles.list.each do |p|
      img, size = @particles.look(p)
      mesh.sprite([p.x, p.y, p.z], size, size, right, up, @atlas.add(img))
    end
  end

  # Axes de l'écran dans le monde : droite (au sol) et haut (incliné comme
  # la caméra), plus la direction du regard.
  def facing_axes(camera)
    a = camera.heading * Math::PI / 180
    right = [Math.cos(a), Math.sin(a), 0.0]
    f = camera.target.zip(camera.eye).map { |t, e| t - e }
    n = Math.sqrt(f.sum { |v| v * v })
    f = f.map { |v| v / n }
    up = cross(f, right)
    up = up.map(&:-@) if up[2].negative?
    [right, up, f]
  end

  def cross(a, b) = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]

  def normalize(v)
    n = Math.sqrt(v.sum { |c| c * c })
    n < 1e-6 ? nil : v.map { |c| c / n }
  end

  # Piétons et joueur : images debout tournées vers la caméra ; on choisit
  # l'angle de la planche selon d'où la caméra regarde le personnage.
  def add_people(ground, opaque, camera, show_player)
    shadow_uv = @atlas.add(Crowd.shadow)
    people = visible(@crowd.peds, camera, 20).map { |p| [p, p.down?] }
    people << [@player, false] if show_player
    a = camera.heading * Math::PI / 180
    rx = Math.cos(a) # droite de l'écran, au sol
    ry = Math.sin(a)

    people.each do |p, down|
      if down # corps au sol : toujours à plat
        img, alpha = p.sprite
        ground.flat_rot(p.x, p.y, 0, img.width, img.height, p.angle, @atlas.add(img), [1, 1, 1, alpha])
        next
      end

      ground.flat_rot(p.x, p.y, 0, 9, 9, 0, shadow_uv) # ombre ronde
      # angle entre la direction du personnage et la caméra (0 = il nous fait face)
      rel = (Gosu.angle(p.x, p.y, camera.eye[0], camera.eye[1]) - p.angle) % 360
      view = ((rel + 22.5) / 45).floor % 8
      mirror = view > 4
      img = p.sheet[[mirror ? 8 - view : view, p.stride]]
      opaque.billboard(p.x, p.y, img.width, img.height, rx, ry, @atlas.add(img), mirror, z: p.bob)
    end
  end

  LIGHT_DARK = Mesh.rgba([40, 42, 44]).freeze
  FACE_SIDE = { [0, 1] => :south, [0, -1] => :north, [1, 0] => :east, [-1, 0] => :west }.freeze

  # Tête de feu : boîtier sombre, la face éclairée tournée vers les voitures.
  def add_light_head(mesh, l)
    state = @scenery.light_state(l.axis, l.offset)
    wide_x = l.fx.zero?
    hx = wide_x ? 2.5 : 2.0
    hy = wide_x ? 2.0 : 2.5
    face = FACE_SIDE[[l.fx, l.fy]]
    dark = [@atlas.white, LIGHT_DARK]
    sides = Mesh::NORMALS.keys.to_h { |s| [s, dark] }
    sides[face] = [@atlas.add(@scenery.art[:light_faces][state]), Mesh::WHITE]
    top = [@atlas.add(@scenery.light_top(face, state)), Mesh::WHITE]
    z0, z1 = Scenery::LIGHT_HEAD
    mesh.box(l.x - hx, l.y - hy, l.x + hx, l.y + hy, z0, z1, sides, top)
  end

  POLE_COLOR = Mesh.rgba([78, 80, 86]).freeze

  HEAD_COLOR = Mesh.rgba([120, 124, 130]).freeze

  # Poteau qui bascule autour de son pied, dans le sens du choc.
  def add_falling(mesh, it)
    lamp = it.is_a?(Scenery::Lamp)
    len = lamp ? Scenery::POLE_H : Scenery::LIGHT_HEAD.last
    tilt = @scenery.tilt(it) * Math::PI / 180
    a = it.fallen * Math::PI / 180
    ux = Math.sin(a) # direction de la chute, au sol
    uy = -Math.cos(a)
    axis = [ux * Math.sin(tilt), uy * Math.sin(tilt), Math.cos(tilt)] # axe du poteau
    side = [-uy, ux, 0.0] # perpendiculaire à la chute, à l'horizontale
    white = @atlas.white
    mesh.beam([it.x, it.y, 0.0], axis, len, 1.0, side, white, POLE_COLOR)
    # tête (lampe ou boîtier du feu) au bout du poteau
    head_base = [it.x + axis[0] * (len - 3), it.y + axis[1] * (len - 3), axis[2] * (len - 3)]
    mesh.beam(head_base, axis, 5.0, lamp ? 2.5 : 2.2, side, white, lamp ? HEAD_COLOR : LIGHT_DARK)
  end

  # Poteau arraché, couché au sol dans le sens du choc.
  def add_fallen(mesh, it)
    len = it.is_a?(Scenery::Lamp) ? Scenery::POLE_H : Scenery::LIGHT_POLE_H + 6
    a = it.fallen * Math::PI / 180
    ux = Math.sin(a)
    uy = -Math.cos(a)
    ex = it.x + ux * len
    ey = it.y + uy * len
    px = -uy * 1.2
    py = ux * 1.2
    white = @atlas.white
    mesh.quad([it.x - px, it.y - py, 0], [it.x + px, it.y + py, 0], [ex + px, ey + py, 0], [ex - px, ey - py, 0],
              white, Mesh::UP, POLE_COLOR)
    head = if it.is_a?(Scenery::Lamp) then @scenery.art[:lamp_head]
           else @scenery.light_top(:north, :red)
           end
    mesh.flat_rot(ex, ey, 0, head.width * 1.3, head.height * 1.3, it.fallen, @atlas.add(head))
  end

  # Panneau arraché : le poteau bascule (puis reste couché), la plaque à
  # deux faces suit, toujours dans le prolongement du poteau.
  def add_falling_sign(mesh, it)
    tilt = @scenery.tilt(it) * Math::PI / 180
    a = it.fallen * Math::PI / 180
    ux = Math.sin(a)
    uy = -Math.cos(a)
    axis = [ux * Math.sin(tilt), uy * Math.sin(tilt), Math.cos(tilt) + 0.0]
    side = [-uy, ux, 0.0]
    white = @atlas.white
    z0 = Scenery::SIGN_POLE
    plates = @scenery.art[:sign_plates][it.kind]
    w = plates[:front].width
    lift = 1.2 # couché : au-dessus du sol (le poteau a une épaisseur)
    base = [it.x, it.y, lift * Math.sin(tilt)]
    r0 = [it.fy.to_f, -it.fx.to_f, 0.0]
    d = r0.zip(axis).sum { |p, q| p * q }
    right = normalize(r0.zip(axis).map { |p, q| p - q * d }) || side
    normal = cross(axis, right)
    # poteau derrière la plaque, comme debout
    pole_base = base.zip(normal).map { |p, n| p - n * WorldMesh::BACK_POLE }
    mesh.beam(pole_base, axis, z0 + w / 2.0, 0.8, side, white, POLE_COLOR)
    [[:front, WorldMesh::PLATE_GAP, 1], [:back, -WorldMesh::PLATE_GAP, -1]].each do |face, off, dir|
      at = (0..2).map { |k| base[k] + axis[k] * z0 + normal[k] * off }
      mesh.standing(at, w, w, right.map { |v| v * dir }, axis, @atlas.add(plates[face]))
    end
  end

  def draw_skids(skids, matrix)
    upload_skids(skids)
    count = [skids.total, SkidMarks::MAX].min
    return if count.zero?

    glEnable(GL_BLEND)
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
    glUseProgram(@skid_prog)
    glUniformMatrix4fv(@u_skid_camera, 1, GL_FALSE, matrix)
    set_fog(@skid_prog)
    glBindVertexArray(@skid_vao)
    glDrawArrays(GL_TRIANGLES, 0, count * 6)
    glDisable(GL_BLEND)
  end

  def upload_skids(skids)
    news = skids.since(@skid_sent)
    @skid_sent = skids.total
    return if news.empty?

    glBindBuffer(GL_ARRAY_BUFFER, @skid_vbo)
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

  def draw_car_shadows(cars, matrix)
    return if cars.empty?

    glUseProgram(@car_prog)
    glUniformMatrix4fv(@u_car_camera, 1, GL_FALSE, matrix)
    set_fog(@car_prog)
    glUniform1i(@u_car_shadow, 1)
    glUniform2f(@u_car_shift, 3.0, 4.0)
    cars.each do |c|
      glBindVertexArray(@models[c.kind][:vao])
      glUniform3f(@u_car, c.x, c.y, c.angle * Math::PI / 180)
      glDrawArrays(GL_TRIANGLES, 0, CarModel::SHADOW_VERTS)
    end
  end

  def draw_car_bodies(cars, matrix)
    return if cars.empty?

    glUseProgram(@car_prog)
    glUniformMatrix4fv(@u_car_camera, 1, GL_FALSE, matrix)
    set_fog(@car_prog)
    glActiveTexture(GL_TEXTURE0)
    glUniform1i(@u_car_shadow, 0)
    glUniform2f(@u_car_shift, 0.0, 0.0)
    cars.each do |c|
      model = @models[c.kind]
      glBindVertexArray(model[:vao])
      glBindTexture(GL_TEXTURE_2D, car_texture(c))
      glUniform3f(@u_car, c.x, c.y, c.angle * Math::PI / 180)
      glUniform2f(@u_car_wheels, c.wheel_spin, c.wheel_steer)
      glDrawArrays(GL_TRIANGLES, CarModel::SHADOW_VERTS, model[:count] - CarModel::SHADOW_VERTS)
    end
  end
end
