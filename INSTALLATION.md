# Installer LUMEN sur tes iPhone depuis Windows

Tu n'as pas de Mac : on fait compiler le projet par un Mac virtuel gratuit (GitHub Actions), puis tu signes et installes l'app
depuis Windows avec Sideloadly. Aucun fichier IPA ne s'installe sans signature : c'est l'étape 3.

## 1. Mettre le projet sur GitHub

1. Crée un compte sur github.com (gratuit).
2. Clique **New repository**. Nom : `lumen`. **Public** (compilation macOS gratuite et illimitée ; le code ne contient rien de secret).
   En privé ça marche aussi, mais le quota gratuit de minutes macOS est limité.
3. Sur la page du dépôt vide : **uploading an existing file**, puis glisse **tout le contenu du dossier `LUMEN`**
   (dossiers `Lumen`, `LumenTests`, `.github`, et les fichiers `project.yml`, `README.md`…).
   ⚠ Le dossier `.github` est caché sous Windows : active « Éléments masqués » dans l'Explorateur, ou utilise GitHub Desktop.
   Valide avec **Commit changes**.

## 2. Compiler

1. Onglet **Actions** → workflow **Build LUMEN** (il démarre tout seul après le commit, sinon **Run workflow**).
2. Attends 5 à 15 minutes. Un point vert = compilation réussie.
3. Clique sur l'exécution, descends à **Artifacts** et télécharge **Lumen-unsigned-ipa** (un .zip contenant `Lumen-unsigned.ipa`).
4. Si le point est rouge : télécharge l'artefact **logs** (`build.log`) et envoie-moi les erreurs, je corrige.
   Les tests sont indépendants : un test rouge n'empêche pas d'obtenir l'IPA.

## 3. Signer et installer (Sideloadly)

1. Installe **iTunes** et **iCloud** depuis le site d'Apple (pas la version Microsoft Store), puis **Sideloadly** (sideloadly.io).
2. Sur chaque iPhone : branche-le en USB, « Faire confiance à cet ordinateur ».
   **Réglages > Confidentialité et sécurité > Mode développeur** : active-le (redémarrage demandé).
3. Dans Sideloadly : glisse `Lumen-unsigned.ipa`, saisis ton **Apple ID** (gratuit, une double authentification peut être demandée),
   clique **Start**. Fais-le pour l'iPhone 11 puis pour l'iPhone 16e.
4. Sur l'iPhone : **Réglages > Général > VPN et gestion de l'appareil** → ton identifiant → **Faire confiance**.
5. Ouvre LUMEN et accepte les accès caméra, micro et photos.

### Limites de la signature gratuite

* L'app **expire après 7 jours** : réinstalle-la avec Sideloadly (les photos restent dans Photos).
* 3 apps maximum installées ainsi par Apple ID, et un nombre limité d'identifiants par semaine.
* Pour lever ces limites : programme Apple Developer payant (99 €/an), non requis ici.

## 4. Changer l'identifiant de l'app (si Sideloadly se plaint)

Dans `project.yml`, change `PRODUCT_BUNDLE_IDENTIFIER` (ex. `com.tonprenom.lumen`) puis recommite : il doit être unique.

## 5. Recommencer après une correction

À chaque modification de fichier sur GitHub, une nouvelle compilation démarre : retélécharge l'IPA et réinstalle-le.

## Et sans Sideloadly, directement depuis Safari ?

Voir **docs/INSTALLATION-SAFARI.md** : explication des options réelles (TestFlight, AltStore, etc.) et pourquoi
un téléchargement « façon site de serveur privé » n'est pas une installation propre.
