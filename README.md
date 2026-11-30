# 822.MOD

Petite app Mac qui convertit les vidéos des caméscopes numériques des années 2000
(.MOD, .TOD, .MPG — JVC Everio, Canon FS, Panasonic SDR, Sony DCR-SR…)
en MP4 lisibles partout : Mac, iPhone (AirDrop → Photos), TV, Premiere Pro.

## Utilisation

1. Branche la caméra ou la carte SD.
2. Glisse la caméra, la carte ou le dossier des vidéos dans la fenêtre.
3. Les vidéos arrivent dans **Bureau › Vidéos converties**, nommées par date de tournage.
   Le bouton « Changer… » permet de choisir un autre dossier ; l'app s'en souvient.

Rien à régler : l'app trouve les vidéos dans tous les sous-dossiers, désentrelace,
corrige le format 4:3 / 16:9 grâce aux fichiers .MOI et convertit le son.
Le réglage « Format de l'image » sert seulement si une vidéo sort écrasée.

## Installation

1. Télécharge **822.MOD.zip** dans la page *Releases* (version « latest »).
2. Décompresse et glisse **822.MOD** dans le dossier Applications.
3. Première ouverture : clic droit sur l'app → **Ouvrir** → **Ouvrir**
   (ou Réglages Système › Confidentialité et sécurité › « Ouvrir quand même »).
   L'app n'est pas signée par Apple, c'est normal.

## Modes de sortie

- **.MP4 (désentrelacé)** (par défaut) : H.264 CRF 18, désentrelacé en 50p / 60p (yadif),
  pixels carrés, son AAC 192 kb/s. Lisible partout, AirDrop direct vers Photos.
- **.MOV (entrelacé)** : vidéo MPEG-2 d'origine copiée sans perte, toujours entrelacée (50i / 60i),
  format 4:3 / 16:9 conservé, son converti en PCM. Pour le montage ou 822.DV.

Le choix est mémorisé. Les originaux ne sont jamais modifiés.

ffmpeg est intégré à l'app (builds statiques de ffmpeg.martin-riedl.de, licence GPL).
