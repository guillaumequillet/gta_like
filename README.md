# GTA-like (Ruby / Gosu / OpenGL)

Un jeu de ville ouverte façon GTA, en Ruby. Pixel-art et low poly, tout est
généré par le code (textures, ville, sons).

- Vue poursuite en 3D façon GTA 3, rendu pixel art net (basse résolution agrandie)
- Cycle jour / nuit : lampadaires, phares, fenêtres allumées, ciel étoilé
- Ville procédurale à l'américaine : grille de rues avec des pâtés de tailles
  variées, une avenue 2 x 2 voies à terre-plein planté, une grande diagonale
  (pâtés coupés en triangles, petites places, carrefours à 5 et 6 branches
  avec des feux à 3 temps), un grand parc avec son bassin
- Bâtiments en 3D, mobilier urbain, feux tricolores, trottoirs en relief
- Un fleuve traverse la ville : quais avec promenade et parapets, deux ponts
  de pierre à arches, eau qui coule
- Commerces à enseigne (boulangerie, pharmacie, café...), supermarché avec
  parking, station-service (auvent, pompes, totem des prix), hôpital
- Voitures et camionnettes à la physique arcade (dérapages, chocs)
- Trafic qui respecte les feux, piétons qui traversent aux passages piétons

## Installation

```
gem install gosu opengl-bindings
ruby main.rb
```

## Commandes

| | Clavier (AZERTY) | Manette Xbox |
|---|---|---|
| Se déplacer / tourner | ZQSD ou flèches | Stick gauche |
| Courir | Maj | A |
| Monter / descendre d'un véhicule | E | Y |
| Accélérer / freiner | Z / S | RT / LT |
| Frein à main | Espace | RB ou B |
| Klaxon | H | LB |
| Caméra | F6 (résolution) | Stick droit |
| Avancer l'heure (+1 h) | F7 | |
| Minimap | Tab | Menu |
| Debug, son, capture | F3, F4, F12 | |

## Organisation du code

| | |
|---|---|
| `lib/game.rb` | la fenêtre : crée le monde, boucle de jeu, voitures du joueur, dégâts, mission |
| `lib/city.rb`, `tilemap.rb`, `buildings.rb`, `scenery.rb` | plan de la ville, sol et collisions, immeubles, mobilier et feux |
| `lib/car.rb`, `car_collisions.rb`, `traffic.rb` | physique des véhicules, chocs, circulation automatique |
| `lib/player.rb`, `pedestrians.rb`, `walker.rb` | le joueur à pied, les piétons, leur marche commune |
| `lib/camera.rb` | caméra poursuite (orbite au stick droit, contournement des murs) |
| `lib/input.rb` | manette (`Pad`) et commandes du jeu (`Controls`) |
| `lib/hud.rb`, `minimap.rb`, `compass.rb`, `gps.rb` | interface |
| `lib/audio.rb`, `synth.rb` | sons (générés, ou remplacés par `assets/sounds/`) |
| `lib/textures/` | toutes les images, dessinées pixel par pixel, par thème |
| `lib/gl/` | rendu OpenGL : `gl_world.rb` (ordre de dessin), `shaders.rb`, géométrie fixe (`world_mesh.rb`, `diagonal_ground.rb`) et de chaque image (`dynamic_scene.rb`), ciel, voitures, traces, lumières |

## Outils

- `ruby tools/screenshot.rb [fichier.png]` : une capture du jeu au démarrage.
- `ruby tools/scenes.rb <dossier>` : capture 5 scènes reproductibles (jour, nuit,
  conduite, marche) ; `ruby tools/scenes.rb <dossier_a> <dossier_b>` compare deux
  séries pixel par pixel, pour vérifier qu'une modification ne change pas l'image.
