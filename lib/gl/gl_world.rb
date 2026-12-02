require_relative "gl_util"
require_relative "shaders"
require_relative "glow"
require_relative "world_mesh"
require_relative "dynamic_scene"
require_relative "scene_lights"
require_relative "sky_dome"
require_relative "skid_layer"
require_relative "car_renderer"
require_relative "diagonal_ground"

# Rendu de tout le monde du jeu en OpenGL (Gosu ne dessine que l'interface).
#
# Le monde est dessiné en perspective (caméra poursuite) dans une image basse
# résolution (FBO, 640 x 360 par défaut), agrandie ensuite sans lissage :
# de gros pixels nets.
#
# Ordre de dessin d'une image :
#   0. le ciel, en fond
#   1. sol (tuiles) puis traces de pneus
#   2. ce qui est posé au sol et transparent : ombres, corps, poteaux tombés
#   3. tout ce qui est opaque, avec le tampon de profondeur (aucun tri !) :
#      bâtiments, mobilier, personnages, têtes de feux, voitures
#   4. ombres des équipements sur les toits
#   5. agrandissement dans la fenêtre
class GLWorld
  include OpenGL

  # Taille maximale de l'image basse résolution (la plus fine ; on n'en
  # utilise qu'une partie avec de plus gros pixels).
  MAX_W = (Config::WIDTH / Camera::PIXEL_SIZES.min).ceil
  MAX_H = (Config::HEIGHT / Camera::PIXEL_SIZES.min).ceil

  # Sommets du maillage du monde : position, texture, normale, couleur.
  WORLD_LAYOUT = [[0, 3], [1, 2], [2, 3], [3, 4]].freeze

  def initialize(city:, tilemap:, buildings:, scenery:, crowd:, player:, particles:, mission:)
    @city = city
    @tilemap = tilemap
    @buildings = buildings
    @scenery = scenery
    @crowd = crowd
    @player = player
    @particles = particles
    @mission = mission
    @lights = SceneLights.new(scenery)
  end

  # À appeler dans Game#draw, avant l'interface Gosu.
  # show_player : le joueur est à pied (sinon il est dans sa voiture).
  def draw(camera, cars, skids, show_player, day)
    Gosu.gl(-100) do
      setup unless @ready
      @lights.update(camera, cars, day)
      render(camera, cars, skids, show_player)
    end
  end

  private

  # ------------------------------------------------------------- création

  # Création des objets OpenGL (il faut que le contexte de Gosu soit actif).
  def setup
    @ground_prog = ShaderProgram.new(Shaders::GROUND_VS, Shaders::GROUND_FS)
    @world_prog = ShaderProgram.new(Shaders::WORLD_VS, Shaders::WORLD_FS)
    @blit_prog = ShaderProgram.new(Shaders::BLIT_VS, Shaders::BLIT_FS)
    build_ground
    build_world
    @sky = SkyDome.new
    @skid_layer = SkidLayer.new
    @car_renderer = CarRenderer.new(@city)
    build_fbo
    @blit_vao = GLUtil.vertex_array(GLUtil.vertex_buffer([-1, -1, 0, 0, 1, -1, 1, 0, 1, 1, 1, 1,
                                                          -1, -1, 0, 0, 1, 1, 1, 1, -1, 1, 0, 1]),
                                    [[0, 2], [1, 2]])
    @ready = true
  end

  # Toutes les tuiles différentes du sol, chacune dans sa propre couche d'un
  # "tableau de textures" : vues de loin (versions réduites), elles ne se
  # mélangent jamais avec leurs voisines (pas de liserés aux jointures).
  # Puis un maillage unique pour toute la carte (envoyé une fois au GPU).
  def build_ground
    t = Config::TILE
    layers = {}.compare_by_identity # image Gosu -> numéro de couche
    @tilemap.each_tile { |_, _, _, img| layers[img] ||= layers.size }
    @tilemap.each_face { |*, img| layers[img] ||= layers.size }
    diag_tiles = @tilemap.diagonal_tiles.transform_values { |img| layers[img] ||= layers.size }
    @ground_tex = tile_array(layers.keys.map(&:to_blob).join, layers.size)

    verts = []
    @tilemap.each_tile do |tx, ty, z, img|
      n = layers[img]
      x0 = tx * t
      y0 = ty * t
      x1 = x0 + t
      y1 = y0 + t
      verts.push(x0, y0, z, 0, 0, n, x1, y0, z, 1, 0, n, x1, y1, z, 1, 1, n,
                 x0, y0, z, 0, 0, n, x1, y1, z, 1, 1, n, x0, y1, z, 0, 1, n)
    end
    # faces verticales (bordures, quais, ponts) : texture du haut vers le bas
    @tilemap.each_face do |(ax, ay), (bx, by), lo, hi, img|
      n = layers[img]
      verts.push(ax, ay, hi, 0, 0, n, bx, by, hi, 1, 0, n, bx, by, lo, 1, 1, n,
                 ax, ay, hi, 0, 0, n, bx, by, lo, 1, 1, n, ax, ay, lo, 0, 1, n)
    end
    @ground_count = verts.size / 6
    @ground_vao = GLUtil.vertex_array(GLUtil.vertex_buffer(verts), [[0, 3], [1, 3]])
    diag = DiagonalGround.vertices(@city, diag_tiles)
    @diag_count = diag.size / 6
    @diag_vao = GLUtil.vertex_array(GLUtil.vertex_buffer(diag.empty? ? [0.0] * 6 : diag), [[0, 3], [1, 3]])
  end

  # Tableau de textures de tuiles (une couche par tuile), avec mipmaps.
  def tile_array(data, count)
    t = Config::TILE
    tex = GLUtil.gen(:glGenTextures)
    glBindTexture(GL_TEXTURE_2D_ARRAY, tex)
    glTexImage3D(GL_TEXTURE_2D_ARRAY, 0, GL_RGBA8, t, t, count, 0, GL_RGBA, GL_UNSIGNED_BYTE, data)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    # de près, gros pixels nets ; de loin (texture réduite), moyenne lissée :
    # sinon les traits fins (lignes de la route) scintillent en bougeant
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_MAG_FILTER, GL_NEAREST)
    glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR)
    glTexParameterf(GL_TEXTURE_2D_ARRAY, GLUtil::MAX_ANISOTROPY, 16.0)
    glGenerateMipmap(GL_TEXTURE_2D_ARRAY)
    glBindTexture(GL_TEXTURE_2D_ARRAY, 0)
    tex
  end

  # Bâtiments + mobilier : géométrie fixe, envoyée une fois. Les images qui
  # servent à chaque image (personnages, feux, fumée) vont aussi dans l'atlas.
  def build_world
    @atlas = Atlas.new
    (@crowd.images + @player.images + @scenery.sprite_images + Particles.all_images).each { |img| @atlas.add(img) }
    @world = WorldMesh.new(@atlas, @buildings, @scenery, @city)
    @static = {
      opaque: static_buffer(@world.opaque),
      ground: static_buffer(@world.ground_alpha),
      roof: static_buffer(@world.roof_alpha)
    }
    @dynamic = DynamicScene.new(@atlas, scenery: @scenery, crowd: @crowd, player: @player,
                                        particles: @particles, mission: @mission)
    @world_tex, @world_glow = @atlas.upload
    @fallen_seen = 0
    @dyn_vbo = GLUtil.gen(:glGenBuffers)
    @dyn_vao = GLUtil.vertex_array(@dyn_vbo, WORLD_LAYOUT)
  end

  def static_buffer(mesh)
    vbo = GLUtil.vertex_buffer(mesh.data.empty? ? [0.0] * Mesh::FLOATS : mesh.data)
    { vbo: vbo, vao: GLUtil.vertex_array(vbo, WORLD_LAYOUT), count: mesh.count }
  end

  # Image basse résolution + tampon de profondeur.
  def build_fbo
    @fbo_tex = GLUtil.texture(MAX_W, MAX_H)
    depth = GLUtil.gen(:glGenRenderbuffers)
    glBindRenderbuffer(GL_RENDERBUFFER, depth)
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, MAX_W, MAX_H)
    glBindRenderbuffer(GL_RENDERBUFFER, 0)
    @fbo = GLUtil.gen(:glGenFramebuffers)
    glBindFramebuffer(GL_FRAMEBUFFER, @fbo)
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, @fbo_tex, 0)
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, depth)
    status = glCheckFramebufferStatus(GL_FRAMEBUFFER)
    glBindFramebuffer(GL_FRAMEBUFFER, 0)
    raise "Framebuffer incomplet (#{status})" unless status == GL_FRAMEBUFFER_COMPLETE
  end

  # ----------------------------------------------------------------- dessin

  def render(camera, cars, skids, show_player)
    prev_fbo = GLUtil.get_int(GL_DRAW_FRAMEBUFFER_BINDING)[0]
    viewport = GLUtil.get_int(GL_VIEWPORT)[0, 4]
    glPushAttrib(GL_ALL_ATTRIB_BITS)

    zoom = camera.pixel_size # taille d'un gros pixel à l'écran
    bw = (Config::WIDTH / zoom).ceil
    bh = (Config::HEIGHT / zoom).ceil
    glBindFramebuffer(GL_FRAMEBUFFER, @fbo)
    glViewport(0, 0, bw, bh)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_BLEND)
    glDisable(GL_CULL_FACE)
    glDepthMask(GL_TRUE)
    glClearColor(*@lights.fog_color, 1.0) # le ciel
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT)

    matrix = GLUtil.chase_matrix(camera.eye, camera.target, Camera::FOV, bw.to_f / bh,
                                 2.0, Camera::VIEW_DIST + 60)
    shown_cars = camera.nearby(cars, 60)
    remove_fallen_from_static
    dyn_ground, dyn_opaque = @dynamic.build(camera, show_player)

    # 0. Le ciel, en fond.
    @sky.draw(matrix, camera.eye, @lights)

    # 1. Sol (en relief : trottoirs, quais, avec la profondeur), puis traces
    #    de pneus (sans profondeur, posées par-dessus).
    glEnable(GL_DEPTH_TEST)
    glDepthFunc(GL_LEQUAL)
    @ground_prog.use
    @ground_prog.matrix("u_camera", matrix)
    @lights.apply(@ground_prog)
    @ground_prog.float("u_time", (Gosu.milliseconds % 600_000) / 1000.0)
    @ground_prog.float("u_water", -City::WATER_DEPTH + 0.5)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D_ARRAY, @ground_tex)
    glBindVertexArray(@ground_vao)
    glDrawArrays(GL_TRIANGLES, 0, @ground_count)
    # la diagonale, posée sur les cases (décalée vers l'œil : pas de scintillement)
    glEnable(GL_POLYGON_OFFSET_FILL)
    glPolygonOffset(-1.0, -4.0)
    glBindVertexArray(@diag_vao)
    glDrawArrays(GL_TRIANGLES, 0, @diag_count)
    glDisable(GL_POLYGON_OFFSET_FILL)
    glBindTexture(GL_TEXTURE_2D_ARRAY, 0)
    glDisable(GL_DEPTH_TEST)
    @skid_layer.draw(skids, matrix, @lights)

    # 2. Au sol, transparent : ombres, corps, poteaux tombés.
    glEnable(GL_BLEND)
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
    use_world(matrix, :transparent)
    draw_static(:ground)
    draw_dynamic(dyn_ground)
    @car_renderer.draw_shadows(shown_cars, matrix, @lights)
    glDisable(GL_BLEND)

    # 3. Opaque, avec le tampon de profondeur : plus besoin de trier.
    glEnable(GL_DEPTH_TEST)
    glDepthFunc(GL_LEQUAL)
    use_world(matrix, :opaque)
    # bâtiments et mobilier fixe : jamais découpés près de la caméra (sinon
    # on verrait à travers un mur tout proche)
    @world_prog.float("u_near", 0.0)
    draw_static(:opaque)
    @world_prog.float("u_near", SceneLights::NEAR_CUT)
    draw_dynamic(dyn_opaque)
    @car_renderer.draw_bodies(shown_cars, matrix, @lights)

    # 4. Ombres des équipements sur les toits (testées, mais n'écrivent pas
    #    la profondeur).
    glEnable(GL_BLEND)
    glDepthMask(GL_FALSE)
    use_world(matrix, :transparent)
    draw_static(:roof)
    glDepthMask(GL_TRUE)
    glDisable(GL_BLEND)
    glDisable(GL_DEPTH_TEST)

    # 5. On agrandit l'image dans la fenêtre (x zoom), sans lissage.
    glBindFramebuffer(GL_FRAMEBUFFER, prev_fbo)
    glViewport(*viewport)
    @blit_prog.use
    @blit_prog.float("u_scale", bw * zoom / Config::WIDTH, bh * zoom / Config::HEIGHT)
    @blit_prog.float("u_uv", bw.to_f / MAX_W, bh.to_f / MAX_H)
    glBindTexture(GL_TEXTURE_2D, @fbo_tex)
    glBindVertexArray(@blit_vao)
    glDrawArrays(GL_TRIANGLES, 0, 6)
  ensure
    # On rend à Gosu un état OpenGL propre.
    glBindVertexArray(0)
    glUseProgram(0)
    glActiveTexture(GL_TEXTURE1)
    glBindTexture(GL_TEXTURE_2D, 0)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D, 0)
    glDepthMask(GL_TRUE)
    glBindFramebuffer(GL_FRAMEBUFFER, prev_fbo) if prev_fbo
    glPopAttrib
  end

  # mode : :opaque (éclairé, pixels transparents jetés) ou :transparent
  def use_world(matrix, mode)
    @world_prog.use
    @world_prog.matrix("u_camera", matrix)
    @world_prog.int("u_mode", mode == :opaque ? 0 : 1)
    @lights.apply(@world_prog)
    bind_textures(@world_prog, GL_TEXTURE_2D, @world_tex, @world_glow)
  end

  # Image (unité 0) et texture de lumière (unité 1) d'un programme.
  def bind_textures(prog, target, tex, glow)
    prog.int("u_tex", 0)
    prog.int("u_glow", 1)
    glActiveTexture(GL_TEXTURE1)
    glBindTexture(target, glow)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(target, tex)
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
  # fixe (ils deviennent des triangles vides) ; il sera dessiné à part.
  def remove_fallen_from_static
    list = @scenery.fallen_list
    while @fallen_seen < list.size
      item = list[@fallen_seen]
      @fallen_seen += 1
      ranges = @world.ranges[item] or next
      { opaque: ranges[:opaque], ground: ranges[:ground] }.each do |key, (first, count)|
        next if count.zero?

        zeros = "\0".b * (count * Mesh::FLOATS * 4)
        glBindBuffer(GL_ARRAY_BUFFER, @static[key][:vbo])
        glBufferSubData(GL_ARRAY_BUFFER, first * Mesh::FLOATS * 4, zeros.bytesize, zeros)
      end
      glBindBuffer(GL_ARRAY_BUFFER, 0)
    end
  end
end
