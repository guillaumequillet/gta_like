# GTA-like (Ruby / Gosu / OpenGL)

Un jeu de ville ouverte façon GTA, en Ruby. Pixel-art et low poly, tout est
généré par le code (textures, ville, sons).

- Deux vues : de dessus (GTA 1/2) et poursuite (GTA 3), touche **C**
- Ville procédurale : bâtiments en 3D, mobilier urbain, feux tricolores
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
| Caméra | C (vue), F6 (résolution) | View, stick droit |
| Minimap | Tab | Menu |
| Debug, son, capture | F3, F4, F12 | |
