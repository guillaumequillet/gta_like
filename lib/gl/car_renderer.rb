require_relative "gl_util"
require_relative "shaders"
require_relative "glow"
require_relative "car_model"

# Dessin des véhicules : un modèle 3D par type (voiture, camionnette), une
# texture par [type, couleur] (créée à la demande). Le shader place et
# tourne le modèle, et fait tourner / braquer les roues.
class CarRenderer
  include OpenGL

  LAYOUT = [[0, 3], [1, 3], [2, 3], [3, 4]].freeze # position, texture, normale, roue
  SHADOW_SHIFT = [3.0, 4.0].freeze # l'ombre est décalée (lumière du haut-gauche)

  # city : hauteur du sol (une voiture sur le trottoir est un peu plus haut).
  def initialize(city)
    @city = city
    @prog = ShaderProgram.new(Shaders::CAR_VS, Shaders::CAR_FS)
    # les zones de texture ne dépendent pas de la couleur
    _, car_zones = Textures.car_atlas(Textures::CAR_COLORS[0], Car::WIDTH, Car::LENGTH)
    _, van_zones = Textures.van_atlas(Textures::VAN_COLORS[0])
    @models = {
      car: model(CarModel.vertices(car_zones)),
      van: model(CarModel.van_vertices(van_zones))
    }
    @textures = {}
  end

  # Ombres au sol (transparentes, à dessiner avant les objets opaques).
  def draw_shadows(cars, matrix, lights)
    return if cars.empty?

    start(matrix, lights, shadow: true)
    cars.each do |c|
      glBindVertexArray(@models[c.kind][:vao])
      @prog.float("u_car", c.x, c.y, Geom.rad(c.angle))
      @prog.float("u_lift", lift(c))
      glDrawArrays(GL_TRIANGLES, 0, CarModel::SHADOW_VERTS)
    end
  end

  def draw_bodies(cars, matrix, lights)
    return if cars.empty?

    start(matrix, lights, shadow: false)
    @prog.int("u_tex", 0)
    @prog.int("u_glow", 1)
    cars.each do |c|
      model = @models[c.kind]
      glBindVertexArray(model[:vao])
      tex, glow = textures(c)
      glActiveTexture(GL_TEXTURE1)
      glBindTexture(GL_TEXTURE_2D, glow)
      glActiveTexture(GL_TEXTURE0)
      glBindTexture(GL_TEXTURE_2D, tex)
      @prog.float("u_car", c.x, c.y, Geom.rad(c.angle))
      @prog.float("u_lift", lift(c))
      @prog.float("u_wheels", c.wheel_spin, c.wheel_steer)
      glDrawArrays(GL_TRIANGLES, CarModel::SHADOW_VERTS, model[:count] - CarModel::SHADOW_VERTS)
    end
  end

  private

  # Hauteur moyenne du sol sous les quatre coins : la voiture monte sur le
  # trottoir par demi-marches.
  def lift(car) = car.corners.sum { |x, y| [@city.ground_z(x, y), 0.0].max } / 4.0

  def start(matrix, lights, shadow:)
    @prog.use
    @prog.matrix("u_camera", matrix)
    lights.apply(@prog)
    @prog.int("u_shadow", shadow ? 1 : 0)
    @prog.float("u_shift", *(shadow ? SHADOW_SHIFT : [0.0, 0.0]))
  end

  def model(verts)
    vbo = GLUtil.vertex_buffer(verts)
    { vao: GLUtil.vertex_array(vbo, LAYOUT), count: verts.size / CarModel::FLOATS }
  end

  # [texture, texture de lumière] d'un véhicule.
  def textures(car)
    @textures[[car.kind, car.color]] ||= begin
      canvas, = if car.kind == :van then Textures.van_atlas(car.color)
                else Textures.car_atlas(car.color, Car::WIDTH, Car::LENGTH)
                end
      blob = canvas.to_blob
      [blob, Glow.mask(blob)].map { |px| GLUtil.mipmaps(GLUtil.texture(Textures::CAR_ATLAS, Textures::CAR_ATLAS, px), 1) }
    end
  end
end
