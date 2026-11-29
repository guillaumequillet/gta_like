# Synthèse des effets sonores en Ruby pur : on calcule les échantillons,
# puis on les écrit dans un fichier WAV (PCM 16 bits mono) que Gosu peut lire.
#
# Les sons en boucle (moteur, crissement, klaxon) durent un nombre ENTIER de
# périodes de chacune de leurs fréquences : la fin raccorde avec le début,
# sans "clic" à chaque tour de boucle.
module Synth
  RATE = 22_050
  TAU = Math::PI * 2

  module_function

  # Écrit une liste d'échantillons (-1.0..1.0) dans un fichier WAV.
  def write_wav(path, samples)
    data = samples.map { |s| (s.clamp(-1.0, 1.0) * 32_767).round }.pack("s<*")
    header = ["RIFF", 36 + data.bytesize, "WAVE",
              "fmt ", 16, 1, 1, RATE, RATE * 2, 2, 16,
              "data", data.bytesize].pack("a4Va4a4VvvVVvva4V")
    File.binwrite(path, header + data)
  end

  # Ramène le pic à la valeur voulue.
  def normalize(samples, peak = 0.8)
    max = samples.map(&:abs).max
    return samples if max.zero?

    samples.map { |s| s / max * peak }
  end

  # Filtre passe-bas simple (adoucit les aigus).
  # loop: true : pour un son en boucle, on fait un premier passage pour
  # connaître l'état du filtre en fin de son, et on repart de cet état :
  # la fin raccorde alors avec le début (pas de "clic").
  def lowpass(samples, cutoff, loop: false)
    a = 1 - Math.exp(-TAU * cutoff / RATE)
    y = 0.0
    samples.each { |x| y += a * (x - y) } if loop
    samples.map { |x| y += a * (x - y) }
  end

  def highpass(samples, cutoff, loop: false)
    low = lowpass(samples, cutoff, loop: loop)
    samples.each_with_index.map { |x, i| x - low[i] }
  end

  def noise(n, rng) = Array.new(n) { rng.rand * 2 - 1 }

  def length(seconds) = (seconds * RATE).round

  # ---------------------------------------------------------------- sons

  # Filtre résonant passe-bande (biquad "RBJ") : fait "sonner" une fréquence,
  # comme la résonance d'un tuyau d'échappement. loop: voir lowpass.
  def bandpass(samples, freq, q, loop: false)
    w0 = TAU * freq / RATE
    alpha = Math.sin(w0) / (2 * q)
    a0 = 1 + alpha
    b0 = alpha / a0
    b2 = -alpha / a0
    a1 = -2 * Math.cos(w0) / a0
    a2 = (1 - alpha) / a0
    x1 = x2 = y1 = y2 = 0.0
    run = lambda do
      samples.map do |x|
        y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x
        y2 = y1
        y1 = y
      end
    end
    run.call if loop # premier passage : met le filtre "en régime"
    run.call
  end

  # Moteur V8, imité physiquement. Une boucle d'1 s par régime :
  # ENGINE_FREQS = nombre d'explosions par seconde de chaque boucle.
  # (multiples de 8 : un cycle complet du V8 = 8 explosions, la boucle
  # contient donc un nombre entier de cycles et se raccorde parfaitement)
  #
  # Pourquoi plusieurs boucles ? Si l'on accélère une seule boucle, les
  # résonances de l'échappement montent avec le régime : effet "tondeuse".
  # Avec une boucle par régime, ces résonances restent fixes, comme sur
  # une vraie voiture ; le jeu passe en fondu d'une boucle à l'autre.
  ENGINE_FREQS = [40, 64, 96, 136, 184].freeze

  # Ordre des rangées de cylindres d'un V8 "cross-plane" (G = gauche,
  # D = droite) : irrégulier, d'où le "borborygme" typique des V8.
  V8_BANKS = %i[l r l l r l r r].freeze

  ENGINE_LOOP = 6.0 # secondes : assez long pour ne pas entendre la répétition

  # Courbe lente et aléatoire, mais périodique sur la durée de la boucle
  # (somme de quelques sinusoïdes à nombre entier de cycles) : valeurs ~ -1..1.
  def slow_wobble(rng, dur)
    waves = Array.new(4) { |j| [(j + 1) * rng.rand(1..2), rng.rand * TAU, 1.0 / (j + 1)] }
    norm = waves.sum { |_, _, a| a }
    ->(t) { waves.sum { |cycles, ph, a| a * Math.sin(TAU * cycles * t / dur + ph) } / norm }
  end

  def engine(index)
    fire = ENGINE_FREQS.fetch(index).to_f
    rng = Random.new(20 + index)
    dur = ENGINE_LOOP
    n = length(dur)
    load = index / (ENGINE_FREQS.size - 1.0) # 0 = ralenti, 1 = haut régime
    count = (fire * dur).round               # multiple de 8 : cycles complets du V8

    # Le moteur "vit" : le rythme et la force des explosions varient lentement,
    # plus un petit aléa à chaque explosion.
    tempo = slow_wobble(rng, dur)
    power = slow_wobble(rng, dur)
    intervals = Array.new(count) do |k|
      t = k / fire
      (1 + 0.025 * tempo.(t) + rng.rand(-0.012..0.012)) / fire
    end
    scale = dur / intervals.sum # la boucle garde exactement sa durée
    times = []
    acc = 0.0
    intervals.each do |iv|
      times << acc
      acc += iv * scale
    end

    # 1. Impulsions d'échappement : demi-sinusoïde arrondie, plus large à
    #    bas régime (coups sourds), plus serrée en haut.
    pulses = Array.new(n, 0.0)
    base_width = 0.5 / fire * RATE
    times.each_with_index do |t0, k|
      bank = V8_BANKS[k % 8]
      delay = bank == :r ? 0.0006 : 0.0 # rangée droite : tuyau un peu plus long
      start = ((t0 + delay) * RATE).round
      amp = (bank == :r ? 0.82 : 1.0) * (1 + 0.12 * power.(t0) + rng.rand(-0.09..0.09))
      width = (base_width * rng.rand(0.9..1.1)).round
      width.times do |i|
        ph = i.to_f / width
        v = Math.sin(Math::PI * ph)**2 - 0.3 * Math.sin(Math::PI * 2 * ph) # pression puis dépression
        pulses[(start + i) % n] += amp * v
      end
    end

    # 2. Résonances de l'échappement, FIXES quel que soit le régime.
    body  = lowpass(pulses, 160, loop: true)
    pipe  = bandpass(pulses, 95, 2.5, loop: true)
    box   = bandpass(pulses, 230, 4.0, loop: true)
    honk  = bandpass(pulses, 520, 3.0, loop: true)

    # 3. Un peu de souffle, modulé par les explosions.
    env = lowpass(pulses.map(&:abs), 40, loop: true)
    hiss = bandpass(noise(n, rng), 700, 1.2, loop: true)

    s = Array.new(n) do |i|
      body[i] * 1.6 + pipe[i] * 2.2 + box[i] * (0.8 + load * 0.8) +
        honk[i] * (0.25 + load * 0.5) + hiss[i] * env[i] * 0.25
    end
    # 4. Silencieux : coupe les aigus (plus ouvert à haut régime), puis
    #    légère saturation.
    s = lowpass(lowpass(s, 650 + load * 500, loop: true), 900 + load * 600, loop: true)
    peak = s.map(&:abs).max
    normalize(s.map { |v| Math.tanh(v / peak * 1.5) }, 0.8)
  end

  # Crissement de pneus (boucle d'1 s) : sifflement aigu qui ondule + bruit.
  def screech
    rng = Random.new(2)
    n = length(1.0)
    hiss = highpass(noise(n, rng), 2500, loop: true)
    phase = 0.0
    s = Array.new(n) do |i|
      t = i.to_f / RATE
      freq = 1150 + 60 * Math.sin(TAU * 6 * t) # 6 ondulations / s
      phase += TAU * freq / RATE
      v = Math.sin(phase) + 0.35 * Math.sin(2 * phase)
      v *= 0.8 + 0.2 * Math.sin(TAU * 13 * t)
      v + hiss[i] * 0.9
    end
    normalize(s, 0.6)
  end

  # Choc : bruit sourd qui retombe vite + résonances métalliques.
  def crash(heavy)
    rng = Random.new(heavy ? 3 : 4)
    dur = heavy ? 0.7 : 0.3
    decay = heavy ? 8.0 : 18.0
    n = length(dur)
    body = lowpass(noise(n, rng), heavy ? 900 : 1800)
    rings = heavy ? [523.0, 787.0, 1210.0, 1630.0] : [910.0, 1480.0, 2210.0]
    s = Array.new(n) do |i|
      t = i.to_f / RATE
      env = Math.exp(-t * decay)
      metal = rings.sum { |f| Math.sin(TAU * f * t) } * 0.12 * Math.exp(-t * decay * 0.7)
      click = t < 0.01 ? (rng.rand * 2 - 1) * (1 - t / 0.01) : 0.0
      body[i] * env * 2.2 + metal + click * 0.8
    end
    normalize(s, heavy ? 0.9 : 0.7)
  end

  # Klaxon : deux notes (la / do#) en ondes presque carrées.
  # loop : boucle d'1 s (klaxon tenu) ; sinon coup bref de 0,35 s.
  def horn(loop)
    dur = loop ? 1.0 : 0.35
    n = length(dur)
    s = Array.new(n) do |i|
      t = i.to_f / RATE
      v = [440.0, 554.0].sum do |f|
        [1, 3, 5, 7].sum { |k| Math.sin(TAU * f * k * t) / k }
      end
      unless loop # attaque et relâchement doux
        v *= [t / 0.01, 1.0].min * [(dur - t) / 0.06, 1.0].min
      end
      v
    end
    normalize(lowpass(s, 3000, loop: loop), 0.55)
  end

  # Portière : "clac" de serrure (ouverture) ou "boum" sourd (fermeture).
  def door(open)
    rng = Random.new(open ? 5 : 6)
    dur = open ? 0.25 : 0.35
    n = length(dur)
    clicks = open ? [0.0, 0.07] : [0.0]
    s = Array.new(n) do |i|
      t = i.to_f / RATE
      v = 0.0
      clicks.each do |c|
        dt = t - c
        v += (rng.rand * 2 - 1) * Math.exp(-dt * 250) if dt >= 0
      end
      unless open
        v += Math.sin(TAU * 70 * t) * Math.exp(-t * 16) * 1.4
        v += Math.sin(TAU * 140 * t) * Math.exp(-t * 22) * 0.6
      end
      v
    end
    normalize(lowpass(s, open ? 4000 : 1500), open ? 0.5 : 0.8)
  end

  # Piéton renversé : coup sourd qui descend.
  def thud
    rng = Random.new(7)
    n = length(0.3)
    body = lowpass(noise(n, rng), 600)
    phase = 0.0
    s = Array.new(n) do |i|
      t = i.to_f / RATE
      phase += TAU * (95 - 45 * t / 0.3) / RATE
      (Math.sin(phase) * 1.2 + body[i] * 1.5) * Math.exp(-t * 14)
    end
    normalize(s, 0.8)
  end

  # Explosion : craquement bref, puis grondement grave qui s'éteint.
  def explosion
    rng = Random.new(11)
    dur = 1.6
    n = length(dur)
    boom = lowpass(noise(n, rng), 260)
    crack = highpass(noise(n, rng), 1500)
    s = Array.new(n) do |i|
      t = i.to_f / RATE
      rumble = Math.sin(TAU * (48 - 14 * t) * t) * Math.exp(-t * 2.5) * 0.5
      boom[i] * Math.exp(-t * 2.2) * 3.0 + crack[i] * Math.exp(-t * 25) * 1.2 + rumble
    end
    normalize(s, 0.95)
  end

  # Petit jingle : notes (Hz) jouées l'une après l'autre, son doux de cloche.
  def jingle(notes, step)
    dur = step * notes.size + 0.5
    s = Array.new(length(dur)) do |i|
      t = i.to_f / RATE
      notes.each_with_index.sum do |f, k|
        u = t - k * step
        next 0.0 if u.negative?

        env = [u / 0.01, 1.0].min * Math.exp(-u * 4.0)
        (Math.sin(TAU * f * u) + 0.3 * Math.sin(TAU * 2 * f * u)) * env
      end
    end
    normalize(s, 0.6)
  end

  # Tous les sons, par nom.
  def all
    {
      **ENGINE_FREQS.each_index.to_h { |i| [:"engine_#{i}", -> { engine(i) }] },
      screech: -> { screech },
      crash: -> { crash(true) },
      crash_light: -> { crash(false) },
      horn: -> { horn(true) },
      horn_short: -> { horn(false) },
      door_open: -> { door(true) },
      door_close: -> { door(false) },
      thud: -> { thud },
      explosion: -> { explosion },
      mission_pass: -> { jingle([523.3, 659.3, 784.0, 1046.5], 0.11) },
      mission_fail: -> { jingle([392.0, 349.2, 311.1, 261.6], 0.16) }
    }
  end
end
