# Ce qu'ont en commun le joueur à pied et les piétons : le cycle de marche
# (pour choisir l'image) et la rotation progressive vers la direction suivie.
#
# La classe qui l'inclut définit STEP_LEN (distance par image d'animation),
# TURN_SPEED (degrés / s), moving? et tient à jour @walk_dist et @angle.
module Walker
  # Jambes au milieu, gauche devant, milieu, droite devant.
  CYCLE = [0, 1, 0, -1].freeze

  # Position dans le cycle de marche : -1, 0 ou 1.
  def stride = moving? ? CYCLE[(@walk_dist / self.class::STEP_LEN).floor % CYCLE.size] : 0

  # Petit rebond de la marche : le corps monte d'un pixel quand les jambes
  # se croisent.
  def bob = moving? && stride.zero? ? 1.0 : 0.0

  private

  # Rotation progressive vers l'angle cible, par le plus court chemin.
  def turn_towards(target, dt)
    diff = Gosu.angle_diff(@angle, target)
    max = self.class::TURN_SPEED * dt
    @angle = (@angle + diff.clamp(-max, max)) % 360
  end
end
