# Les programmes GLSL du rendu du monde.
#
# FOG et LIGHTING sont des morceaux communs, recopiés dans les shaders qui en
# ont besoin (LIGHTING demande que v_world, la position dans le monde, soit
# déclarée avant).
module Shaders
  # Brouillard vers l'horizon : la couleur se fond dans celle du ciel.
  FOG = <<~GLSL
    uniform vec3 u_eye;       // position de l'œil
    uniform vec2 u_fog;       // début / fin du brouillard
    uniform vec3 u_fog_color; // couleur du ciel à l'horizon
    float fog(vec3 w) { return clamp((distance(w, u_eye) - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0); }
  GLSL

  # Lumière du jour, lumières de la nuit (lampadaires, phares) et pixels qui
  # brillent dans le noir (lus dans la texture de lumière, voir Glow).
  # (tailles des tableaux : SceneLights::MAX_LAMPS et MAX_SPOTS)
  LIGHTING = <<~GLSL
    uniform float u_near; // ce qui frôle la caméra n'est pas dessiné
    void near_cut() { if (distance(v_world, u_eye) < u_near) discard; }
    uniform vec3 u_ambient;      // lumière du jour (couleur, selon l'heure)
    uniform float u_night;       // 0 = jour, 1 = nuit
    uniform int u_lamp_count;
    uniform vec4 u_lamps[128];   // lampadaires : x, y, z, rayon
    uniform int u_spot_count;
    uniform vec4 u_spot_pos[32]; // phares : x, y, z, portée
    uniform vec4 u_spot_dir[32]; // phares : direction, cosinus du demi-angle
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
    // base : couleur de la texture ; shaded : avec l'orientation de la face ;
    // glow : lumière propre du pixel (fenêtre allumée, phare...), jamais assombrie.
    vec3 lit(vec3 base, vec3 shaded, vec3 glow) {
      vec3 col = shaded * u_ambient + base * night_lights(v_world);
      return max(col, glow * mix(1.0, 1.1, u_night));
    }
  GLSL

  # ------------------------------------------------------------------ sol
  # Une couche de texture par tuile (tableau de textures) : aucun mélange
  # entre tuiles voisines.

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
    uniform sampler2DArray u_tex;
    uniform float u_time;  // secondes (l'eau qui coule)
    uniform float u_water; // en dessous : surface de l'eau
    #{FOG}
    #{LIGHTING}
    out vec4 o_color;
    void main() {
      near_cut();
      vec4 c;
      if (v_world.z < u_water) {
        // eau : la texture suit le monde et coule doucement vers l'est,
        // avec un léger clapot (deux couches décalées)
        vec2 p = v_world.xy / 16.0;
        vec2 a = p + vec2(u_time * 0.05, sin(u_time * 0.7 + p.x * 0.8) * 0.04);
        vec2 b = p * 1.3 + vec2(u_time * 0.08, 0.37);
        vec2 dx = dFdx(p), dy = dFdy(p);
        vec4 ca = textureGrad(u_tex, vec3(fract(a), v_uv.z), dx, dy);
        vec4 cb = textureGrad(u_tex, vec3(fract(b), v_uv.z), dx * 1.3, dy * 1.3);
        c = max(ca, cb * 0.97); // les vaguelettes claires des deux couches
      } else if (v_uv.x > 500.0) {
        // diagonale : la texture suit le monde (u, v = position / 16 + 1000)
        vec2 p = v_uv.xy - 1000.0;
        c = textureGrad(u_tex, vec3(fract(p), v_uv.z), dFdx(p), dFdy(p));
      } else {
        c = texture(u_tex, v_uv); // tuiles opaques (calques déjà fusionnés)
      }
      // le sol ne brille jamais par lui-même (peinture, fleurs : seulement éclairés)
      o_color = vec4(mix(lit(c.rgb, c.rgb, vec3(0.0)), u_fog_color, fog(v_world)), 1.0);
    }
  GLSL

  # ---------------------------------------------------------------- monde
  # Bâtiments, mobilier, personnages... : texture x couleur du sommet.
  # u_mode 0 : opaque (pixels transparents jetés), éclairé selon la normale
  # u_mode 1 : transparent (ombres au sol...)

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
    uniform sampler2D u_glow;
    uniform int u_mode;
    #{FOG}
    #{LIGHTING}
    out vec4 o_color;
    const vec3 LIGHT = normalize(vec3(-0.5, -0.7, 0.5)); // lumière du haut-gauche
    void main() {
      if (u_mode == 0) near_cut();
      vec4 c = texture(u_tex, v_uv) * v_color;
      vec3 glow = texture(u_glow, v_uv).rgb * v_color.rgb;
      float f = fog(v_world);
      if (u_mode == 1) {
        bool shadow = max(c.r, max(c.g, c.b)) < 0.05;
        vec3 col = shadow ? c.rgb : lit(c.rgb, c.rgb, glow);
        float a = shadow ? c.a * (1.0 - 0.7 * u_night) : c.a;
        o_color = vec4(col, a * (1.0 - f));
        return;
      }
      if (c.a < 0.5) discard;
      // toits ~0,98, façades nord ~1, ouest ~0,98, sud ~0,67, est ~0,72
      float light = min(0.85 + 0.25 * dot(normalize(v_normal), LIGHT), 1.0);
      o_color = vec4(mix(lit(c.rgb, c.rgb * light, glow), u_fog_color, f), 1.0);
    }
  GLSL

  # -------------------------------------------------------------- voitures
  # Le modèle (repère de la voiture) est tourné et placé par le shader, qui
  # fait aussi tourner et braquer les roues.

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
    uniform float u_lift;  // hauteur du sol sous la voiture (trottoir)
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
      v_world = vec3(xy, pos.z + u_lift);
      gl_Position = u_camera * vec4(xy, pos.z + u_lift, 1.0);
    }
  GLSL

  CAR_FS = <<~GLSL
    #version 330 core
    in vec3 v_uv;
    in vec3 v_normal;
    in vec3 v_world;
    uniform sampler2D u_tex;
    uniform sampler2D u_glow;
    uniform int u_shadow;
    #{FOG}
    #{LIGHTING}
    out vec4 o_color;
    const vec3 LIGHT = normalize(vec3(-0.45, -0.6, 0.85)); // du haut-gauche
    void main() {
      float f = fog(v_world);
      if (u_shadow == 1) { o_color = vec4(0.0, 0.0, 0.0, 0.35 * (1.0 - f) * (1.0 - 0.7 * u_night)); return; }
      near_cut();
      vec4 c = texture(u_tex, v_uv.xy / v_uv.z);
      if (c.a < 0.5) discard;
      vec3 glow = texture(u_glow, v_uv.xy / v_uv.z).rgb;
      float light = 0.5 + 0.5 * max(dot(normalize(v_normal), LIGHT), 0.0);
      o_color = vec4(mix(lit(c.rgb, c.rgb * light, glow), u_fog_color, f), 1.0);
    }
  GLSL

  # ------------------------------------------------------ traces de pneus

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
    #{FOG}
    out vec4 o_color;
    void main() { o_color = vec4(0.07, 0.07, 0.08, 0.43 * (1.0 - fog(v_world))); }
  GLSL

  # ------------------------------------------------------------------ ciel
  # Un grand cylindre centré sur l'œil, qui le suit.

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

  # ------------------------------------------- agrandissement à l'écran
  # L'image basse résolution est étirée sur la fenêtre, sans lissage.

  BLIT_VS = <<~GLSL
    #version 330 core
    layout(location = 0) in vec2 a_pos;
    layout(location = 1) in vec2 a_uv;
    uniform vec2 u_scale;  // taille de l'image agrandie / taille de l'écran
    uniform vec2 u_uv;     // partie utilisée de l'image basse résolution
    out vec2 v_uv;
    void main() {
      v_uv = a_uv * u_uv;
      gl_Position = vec4(a_pos * u_scale, 0.0, 1.0);
    }
  GLSL

  BLIT_FS = <<~GLSL
    #version 330 core
    in vec2 v_uv;
    uniform sampler2D u_tex;
    out vec4 o_color;
    void main() { o_color = texture(u_tex, v_uv); }
  GLSL
end
