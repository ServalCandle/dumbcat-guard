# Dumb Cat Security Module (dumbcat-guard)

[繁體中文（台灣用語）](README.zh-Hant.md) ｜ [English](README.md) ｜ **Français (Québec)**

Un module Magisk générique qui fonctionne entièrement en local, sur `127.0.0.1`.
Langues de l'interface : **繁體中文（台灣用語） / English / Français (Québec)**.

## Fonctionnalités

- **Garde d'écran verrouillé** : lorsque l'écran est verrouillé, l'accès ADB / aux données USB est coupé automatiquement, en ne gardant que les ordinateurs autorisés; tout revient à la normale au déverrouillage.
- **Mode îlot (Cast Away)** : un seul geste coupe le réseau mobile (aucun service), le Wi‑Fi, le point d'accès, le Bluetooth et l'ADB sans fil; l'USB ne sert plus qu'à la recharge. Si vous réactivez manuellement le Wi‑Fi ou le Bluetooth, ils sont immédiatement recoupés; tout est rétabli seulement après la désactivation du mode.
- **Panneau local 127.0.0.1:8098** : interface Material 3 Expressive qui suit le mode clair/sombre du système et les couleurs dynamiques du fond d'écran (Android 12+).
  - Coupure complète des données USB et rétablissement automatique programmé
  - Interrupteur ADB sans fil en un geste
  - Interrupteur du mode îlot
  - Gestion des ordinateurs ADB de confiance, autorisation ADB lorsque l'écran est éteint
  - Instructions de sauvetage et de rétablissement
  - Modification du nom d'utilisateur et du mot de passe de connexion du navigateur (fenêtre native intégrée à l'application; l'application elle-même ne demande aucune connexion)
- **Masquage de la carte SIM pour X** : fait croire à X (Twitter) que la carte SIM est celle de **Singtel** (Singapour, `52501`); l'activation ou la désactivation se fait en un geste depuis le panneau, et X redémarre automatiquement après le changement. Nécessite Vector (ou un cadre de type LSPosed) sur l'appareil et que X soit en cours d'exécution.
- **Thèmes et icônes des fêtes** : petites animations et icônes de titre pour 14 fêtes, interrupteur général et interrupteurs individuels, aperçu en direct; 7 couleurs d'icône d'écran d'accueil (modifiables uniquement dans l'application enveloppe).
- **Application enveloppe (Dumb Cat Security Module)** : emballe le panneau local dans une application autonome, avec identifiants de connexion intégrés, fenêtre native de modification du mot de passe et couleurs dynamiques qui suivent le système.
- **Multilingue et multi-résolution** : 繁體中文（台灣用語）, English, Français (Québec); s'adapte aux téléphones, tablettes, mode paysage et largeurs d'écran d'ordinateur.

## Remarques

- Nécessite Magisk (Android 8 ou plus récent); certaines fonctions (coupure réseau du mode îlot, comportement des ROM des fabricants) varient selon l'appareil et la ROM.
- Le masquage de la carte SIM pour X nécessite Vector (`zygisk_vector`) ou LSPosed et n'agit que sur `com.twitter.android`.
- Le changement d'icône d'écran d'accueil n'est possible que dans l'application enveloppe; ouvrir 8098 directement dans un navigateur affiche toujours les effets des fêtes, mais les icônes ne peuvent pas y être changées.

## Avis

Après avoir complètement raté mon examen de conduite en 2023, mon plus haut niveau de scolarité, c'est « avoir décroché de l'école de conduite ». Les ordinateurs, je n'y connais rien pantoute — tout ce qui est ici a été fait par une IA, alors soyez indulgents s'il y a des erreurs.

## Licence

[Unlicense](LICENSE) (domaine public) — aucune condition; utilisation, modification et redistribution libres.
