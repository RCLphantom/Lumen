# LUMEN — caméra professionnelle intelligente pour iPhone

Application iOS native (Swift / SwiftUI / AVFoundation / Core Image / Vision / Core ML-ready / Photos / Core Motion),
gratuite, privée, sans compte, sans serveur, sans publicité. Cible : **iPhone 11** et **iPhone 16e** (iOS 17+).

> **État honnête du projet** : tout le code a été écrit sans pouvoir être compilé ni exécuté dans l'environnement de
> création (Linux, pas de Xcode, pas d'iPhone). Le projet est prêt à compiler, mais **les premières compilations
> peuvent révéler des erreurs de syntaxe ou de comportement** à corriger. Le workflow GitHub te renvoie les journaux
> (`build.log`, `test.log`) : colle-les à Claude pour obtenir les corrections.

## Ce qui est réellement implémenté

| Domaine | Détail |
|---|---|
| Caméra | AVCaptureSession, autofocus, **mise au point manuelle** (si supportée), verrouillage AE/AF (double-tap sur le viseur ou bouton cadenas), EV, **ISO et vitesse manuels**, balance des blancs (préréglages, température K, teinte), zoom (objectifs 0,5×/1×/2× + pincer), flash, torche, retardateur 3/10 s, grille, niveau (horizon + bulle à plat), formats 4:3 / 16:9 / 1:1, histogramme, zones surexposées, focus peaking |
| LUMEN FRAME | Cadrage intelligent inspiré de Frame Camera : rectangle jaune animé (déplacement + poignées de redimensionnement + ratio photo), 3 modes (**AUTO**, **MANUAL**, **TRACK**) + désactivation immédiate, **Auto Zoom** progressif vers le cadre verrouillé (`CameraManager.setZoom`), suivi temporel lissé avec tolérance aux pertes et état **RECHERCHE…** |
| Modes | PHOTO, PORTRAIT (flou logiciel), NUIT, PRO, MACRO (grisé si matériel absent), VIDÉO (720p / 1080p / 4K si supportés) |
| IA | Vision (visages, silhouettes, saillance, suivi d'objet, horizon, classification de scène) + règles de composition en français ; reformulation par **Foundation Models** uniquement si l'appareil et iOS le permettent. Aucun réseau. |
| Studio | Exposition, contraste, luminosité, hautes lumières, ombres, saturation, vibrance, température, teinte, netteté, clarté, grain argentique, vignettage, recadrage (formats + zoom + déplacement), rotation 90°, redressement, avant/après (maintenir l'œil) |
| Filtres | 11 rendus originaux Core Image (Warm Film, Kodak-inspired, Portra-inspired, Fuji-inspired, Vintage, Cinema, Noir & Blanc, Soft Light, Golden Hour, Urban, Natural) avec intensité |
| Galerie | Récentes, Favoris, Albums, tri chronologique, plein écran (zoom, vidéo), EXIF, export JPEG/HEIF, partage (fichier d'origine), suppression |
| Confidentialité | Tout est traité sur l'appareil, aucune transmission |

## Limites assumées (matériel et API publiques)

* **Portrait** : l'API publique d'Apple ne donne pas accès au Portrait matériel de l'app Appareil photo. LUMEN utilise la
  *segmentation des personnes* de Vision + un flou Core Image. Il ne fonctionne que sur des **personnes**, et si personne n'est
  détecté, la photo est enregistrée sans flou (un message l'indique).
* **Nuit** : iOS gère automatiquement le mode Nuit sans l'exposer. LUMEN demande la **priorité qualité maximale** et active
  l'amplification en basse lumière quand elle existe. Ce n'est pas un mode à pose longue.
* **Macro** : exige un ultra grand-angle à mise au point automatique (iPhone 13 Pro et +). **Indisponible sur iPhone 11 et 16e**,
  le mode est donc grisé avec explication.
* **iPhone 16e** : une seule caméra arrière (1× optique). Le « 2× » et l'Auto Zoom au-delà de 1× utilisent un zoom **numérique** (indiqué « ZOOM NUM. ») qui recadre sans améliorer la résolution optique.
* **iPhone 11** : ultra grand-angle 0,5× + grand-angle 1× optiques ; au-delà de 1×, le zoom est numérique. Pas d'Apple Intelligence → l'assistant utilise Vision + règles. Foundation Models exige iOS 26 + appareil compatible.
* **LUMEN FRAME (API publiques iOS)** : `AVCaptureDevice.videoZoomFactor` zoome toujours symétriquement autour du centre optique du capteur (l'API publique AVFoundation ne permet pas de décentrer matériellement le recadrage pendant l'aperçu). Si le sujet est excentré lors du verrouillage, l'Auto Zoom adapte le facteur de zoom et le cadre guide l'utilisateur (ou le mode **TRACK** suit le sujet dans le viseur). De même, l'Auto Zoom numérique est plafonné à un niveau raisonnable (`5×` max ou limite matérielle) afin de préserver la qualité d'image, et les tests sur simulateur ne remplacent pas la validation sur caméra physique.
* **Focus peaking / zebra** : calculés par détection de contours / seuil Core Image sur l'image du viseur (approximations utiles, pas un rendu de cinéma).
* **Retouche non destructive** : l'original n'est jamais modifié ; l'export crée une **nouvelle** photo et les réglages sont mémorisés pour la rouvrir.
* **Recadrage** : formats + zoom + déplacement au doigt (pas de poignées de coin).
* **Chaud / Froid inversé ?** Si les curseurs de température te semblent inversés, mets `warmthSign = -1` dans `ImageEditor.swift`.

## Architecture (MVVM)

```
Lumen/
  App/        LumenApp (point d'entrée)
  Core/       AppSettings, Haptics, Theme, Models, DeviceCapabilities
  Camera/     CameraManager, PhotoCaptureService, ExposureController, FocusController,
              WhiteBalanceController (DeviceControllers.swift), FrameAnalyzer, LevelMonitor
  AI/         AIPhotoAssistant, TipEngine (règles pures), SceneAnalysis,
              LumenFrameModels, LumenFrameGeometry, LumenFrameController
  Editing/    ImageEditor, FilterEngine, EditSettings, ImageCodec, PortraitEffect, PhotoPostProcessor
  Library/    PhotoLibraryManager (Photos Framework)
  Views/      RootView, CameraScreen, SmartFrameOverlay, ProPanel, SettingsView, GalleryView, EditorView
LumenTests/   tests unitaires (logique pure + Core Image)
project.yml   description du projet Xcode (XcodeGen)
.github/workflows/build.yml   compilation + tests + IPA non signé
```

Les `ObservableObject` (`CameraManager`, `PhotoLibraryManager`, `AppSettings`) sont les ViewModels. Les vues ne parlent
qu'à eux. Les analyses en direct passent par `LiveAnalysis`/`LevelMonitor`, observés uniquement par les surcouches.

## Installation depuis Windows (sans Mac)

Voir **INSTALLATION.md** (pas à pas).

## Gestes

* Toucher : mise au point + mesure. **Double-tap** : verrouille AE/AF. Pincer : zoom.
* Bouton ⚙ en haut : réglages et page « Compatibilité de cet appareil ». Bouton ⫶ : panneau PRO.
