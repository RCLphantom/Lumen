# Architecture

* **CameraManager** : possède l'`AVCaptureSession`, une file série dédiée (`lumen.session`) pour toute opération matérielle,
  et publie l'état sur le thread principal. Délègue aux contrôleurs (`ExposureController`, `FocusController`,
  `WhiteBalanceController`) qui verrouillent l'appareil via `lockForConfiguration`.
* **PhotoCaptureService** : `AVCapturePhotoOutput` → `async throws -> CapturedPhoto` (données HEIF/JPEG d'origine).
* **PhotoPostProcessor** : recadrage 16:9 / 1:1 et flou Portrait ; si rien à faire, les données d'origine sont conservées.
* **FrameAnalyzer** : ~8 analyses/s (histogramme, surexposition, peaking, détection/suivi sujet LUMEN FRAME à ~8 Hz si actif) et ~1 analyse IA complète/s sur les images du viseur.
* **AIPhotoAssistant + TipEngine** : Vision produit une `SceneAnalysis` ; `TipEngine` (pur) la transforme en conseils courts.
  Foundation Models, s'il est disponible, reformule ces constats ; sinon rien ne change.
* **LumenFrameEngine + LumenFrameGeometry + SmartFrameOverlay** : moteur pur de cadrage intelligent (`AUTO` / `MANUAL` / `TRACK`), conversion de coordonnées Vision ↔ `aspectFill` ↔ viseur, lissage temporel (EMA + zone morte), tolérance aux pertes et calcul d'Auto Zoom borné aux capacités matérielles réelles (`ZoomCapabilities`).
* **ImageEditor / FilterEngine** : pipeline Core Image appliqué à `EditSettings` (Codable, stockés par photo).
* **PhotoLibraryManager** : Photos Framework (autorisations, fetch, favoris, albums, album « LUMEN », suppression, export).
* **DeviceCapabilities** : détection réelle (AVFoundation) ; `availability(for:)` décide ce que l'interface propose.

Gestion d'erreurs : `LumenError` (messages en français) → `CameraManager.alert` → alerte SwiftUI. Les erreurs non bloquantes
passent par `toast`.
