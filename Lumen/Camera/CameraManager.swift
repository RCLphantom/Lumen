import AVFoundation
import Combine
import SwiftUI

struct FocusIndicator: Equatable, Identifiable {
    let id = UUID()
    let point: CGPoint
    let locked: Bool
}

/// Chef d'orchestre de la caméra : session AVFoundation, modes, réglages et prise de vue.
/// Les opérations matérielles s'exécutent sur `sessionQueue`, l'état publié est mis à jour sur le thread principal.
final class CameraManager: NSObject, ObservableObject {

    enum Authorization { case unknown, granted, denied }

    // MARK: AVFoundation
    let session = AVCaptureSession()
    let previewLayer = AVCaptureVideoPreviewLayer()
    private let sessionQueue = DispatchQueue(label: "lumen.session")
    private let analysisQueue = DispatchQueue(label: "lumen.analysis", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var activeDevice: AVCaptureDevice?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var isConfigured = false
    private var sessionIsVideo = false
    private var audioAllowed = false
    private var zoomBase: CGFloat = 1
    private var opticalMaxFactor: CGFloat = 1

    // MARK: Services
    let exposure = ExposureController()
    let focusController = FocusController()
    let whiteBalance = WhiteBalanceController()
    private(set) lazy var captureService = PhotoCaptureService(output: photoOutput, queue: sessionQueue)
    let live = LiveAnalysis()
    let level = LevelMonitor()
    private let analyzer: FrameAnalyzer
    private let frameEngine = LumenFrameEngine()
    private let frameSeedLock = NSLock()
    private var cachedTrackSeedRect: CGRect?
    private var preLockZoomDisplay: CGFloat?

    weak var settings: AppSettings?
    private var settingsCancellable: AnyCancellable?

    // MARK: État publié
    @Published var authorization: Authorization = .unknown
    @Published var isRunning = false
    @Published var isInterrupted = false
    @Published var mode: CameraMode = .photo
    @Published var position: AVCaptureDevice.Position = .back
    @Published var capabilities = DeviceCapabilities()
    @Published var lenses: [LensOption] = []
    @Published var zoomDisplay: CGFloat = 1
    @Published var isDigitalZoom = false
    @Published var frameState = LumenFrameState()
    @Published var flash: FlashOption = .off
    @Published var torchOn = false
    @Published var timerSeconds = 0
    @Published var countdown: Int?
    @Published var aspect: CaptureAspect = .r43
    @Published var isCapturing = false
    @Published var isRecording = false
    @Published var recordingSeconds = 0
    @Published var videoQuality: VideoQuality = .hd1080
    @Published var aeafLocked = false
    @Published var focusIndicator: FocusIndicator?
    @Published var shutterFlashToken = UUID()
    @Published var alert: AppAlert?
    @Published var toast: String?

    // Réglages manuels
    @Published var evBias: Double = 0
    @Published var manualExposure = false
    @Published var manualISO: Double = 100
    @Published var manualShutter: Double = 1.0 / 60.0
    @Published var manualFocus = false
    @Published var lensPosition: Double = 0.5
    @Published var wbPreset: WhiteBalancePreset = .auto
    @Published var wbTemperature: Double = 5500
    @Published var wbTint: Double = 0

    private var captureTask: Task<Void, Never>?
    private var recordingTimer: Timer?
    private var pinchStart: CGFloat = 1
    private var toastWork: DispatchWorkItem?

    // MARK: Init

    override init() {
        analyzer = FrameAnalyzer(live: live)
        super.init()
        previewLayer.videoGravity = .resizeAspectFill
        analyzer.deviceReadout = { [weak self] in
            guard let d = self?.activeDevice else { return nil }
            return (d.iso, d.exposureDuration.seconds)
        }
        analyzer.levelProvider = { [weak self] in
            guard let level = self?.level else { return nil }
            return (level.isFlat ? nil : level.rollDegrees, level.pitchDegrees)
        }
        analyzer.trackSeedProvider = { [weak self] in
            guard let self else { return nil }
            self.frameSeedLock.lock()
            defer { self.frameSeedLock.unlock() }
            return self.cachedTrackSeedRect
        }
        analyzer.subjectObserver = { [weak self] observation in
            DispatchQueue.main.async {
                self?.handleSubjectObservation(observation)
            }
        }
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.subjectAreaChanged()
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            self?.handleRuntimeError(note)
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.handleSessionInterrupted()
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            self?.handleSessionInterruptionEnded()
        }
    }

    // MARK: Réglages de l'application (analyse en direct)

    func attach(settings: AppSettings) {
        guard self.settings !== settings else { return }
        self.settings = settings
        settingsCancellable = settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncAnalysis() }
        syncAnalysis()
    }

    private func syncAnalysis() {
        let s = settings
        let needSmartFrame = (frameState.mode == .auto && !frameState.isLocked) || frameState.mode == .track
        analyzer.options = AnalysisOptions(
            histogram: s?.showHistogram ?? false,
            peaking: s?.showPeaking ?? false,
            zebra: s?.showZebra ?? false,
            ai: s?.aiAssistantEnabled ?? true,
            smartFrame: needSmartFrame
        )
    }

    // MARK: Démarrage / arrêt

    @MainActor
    func start() async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var granted = status == .authorized
        if status == .notDetermined { granted = await AVCaptureDevice.requestAccess(for: .video) }
        authorization = granted ? .granted : .denied
        guard granted else { return }

        level.start()
        previewLayer.session = session
        let pos = position
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured { self.configureSession(position: pos) }
            if self.isConfigured, !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.isRunning = self.session.isRunning }
        }
    }

    func stop() {
        level.stop()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    private func handleRuntimeError(_ note: Notification) {
        guard let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError else { return }
        if error.code == .mediaServicesWereReset {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if !self.session.isRunning { self.session.startRunning() }
            }
        } else {
            report(LumenError.configuration(error.localizedDescription))
        }
    }

    private func handleSessionInterrupted() {
        isInterrupted = true
        frameEngine.pauseForInterruption()
    }

    private func handleSessionInterruptionEnded() {
        isInterrupted = false
        frameEngine.resumeFromInterruption(timestamp: CACurrentMediaTime())
    }

    // MARK: Configuration de la session

    static func bestDevice(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if position == .front {
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        for type in types {
            if let d = AVCaptureDevice.default(type, for: .video, position: .back) { return d }
        }
        return nil
    }

    /// À appeler sur `sessionQueue`.
    private func configureSession(position: AVCaptureDevice.Position) {
        guard let device = Self.bestDevice(position: position) else {
            report(LumenError.noCamera)
            return
        }
        session.beginConfiguration()
        let preset: AVCaptureSession.Preset = sessionIsVideo ? videoQualityForSession().preset : .photo
        session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .high

        if let old = videoInput { session.removeInput(old); videoInput = nil }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                report(LumenError.configuration("l'entrée vidéo a été refusée."))
                return
            }
            session.addInput(input)
            videoInput = input
        } catch {
            session.commitConfiguration()
            report(LumenError.configuration(error.localizedDescription))
            return
        }

        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        photoOutput.maxPhotoQualityPrioritization = .quality
        if let dims = device.activeFormat.supportedMaxPhotoDimensions.last {
            photoOutput.maxPhotoDimensions = dims
        }

        if !session.outputs.contains(videoDataOutput), session.canAddOutput(videoDataOutput) {
            videoDataOutput.alwaysDiscardsLateVideoFrames = true
            videoDataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoDataOutput.setSampleBufferDelegate(self, queue: analysisQueue)
            session.addOutput(videoDataOutput)
        }
        session.commitConfiguration()

        if let c = videoDataOutput.connection(with: .video), c.isVideoRotationAngleSupported(90) {
            c.videoRotationAngle = 90
        }
        isConfigured = true
        didAttach(device)
    }

    private func videoQualityForSession() -> VideoQuality {
        videoQuality
    }

    /// À appeler sur `sessionQueue` après le changement d'appareil.
    private func didAttach(_ device: AVCaptureDevice) {
        activeDevice = device
        exposure.attach(device)
        focusController.attach(device)
        whiteBalance.attach(device)

        let caps = DeviceCapabilities.detect(device: device, photoOutput: photoOutput)
        let lensInfo = Self.lensOptions(for: device)
        zoomBase = lensInfo.base
        opticalMaxFactor = lensInfo.opticalMax

        try? device.configure { d in
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            d.isSubjectAreaChangeMonitoringEnabled = true
            let start = min(max(lensInfo.base, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
            d.videoZoomFactor = start
        }

        DispatchQueue.main.async {
            self.capabilities = caps
            self.lenses = lensInfo.options
            self.zoomDisplay = 1
            self.isDigitalZoom = false
            self.frameEngine.zoomCapabilities = caps.zoom
            self.frameEngine.isMirrored = (device.position == .front)
            self.frameEngine.currentDisplayZoom = 1
            if self.frameState.isLocked {
                self.frameState = self.frameEngine.unlockFrame()
            }
            self.syncTrackSeedCache()
            self.analyzer.resetObjectTracker()
            self.resetManualState()
            self.rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: self.previewLayer)
            if let c = self.previewLayer.connection, c.isVideoRotationAngleSupported(90) {
                c.videoRotationAngle = 90
            }
            if !caps.availability(for: self.mode).isAvailable { self.mode = .photo }
        }
    }

    private func resetManualState() {
        evBias = 0
        manualExposure = false
        manualFocus = false
        aeafLocked = false
        wbPreset = .auto
        wbTemperature = 5500
        wbTint = 0
        torchOn = false
    }

    // MARK: Objectifs et zoom

    static func formatZoom(_ value: CGFloat) -> String {
        let v = (value * 10).rounded() / 10
        if v == v.rounded() { return "\(Int(v))" }
        return String(format: "%.1f", Double(v)).replacingOccurrences(of: ".", with: ",")
    }

    static func lensOptions(for device: AVCaptureDevice) -> (options: [LensOption], base: CGFloat, opticalMax: CGFloat) {
        let types = device.constituentDevices.map { $0.deviceType }
        let hasUW = types.contains(.builtInUltraWideCamera)
        let hasTele = types.contains(.builtInTelephotoCamera)
        let switchOvers = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let base: CGFloat = hasUW ? (switchOvers.first ?? 2) : 1

        var options: [LensOption] = []
        if hasUW {
            let f = max(1, device.minAvailableVideoZoomFactor)
            options.append(LensOption(id: "uw", label: formatZoom(f / base), factor: f, isOptical: true))
        }
        options.append(LensOption(id: "wide", label: "1", factor: base, isOptical: true))
        var opticalMax = base
        if hasTele {
            let index = hasUW ? 1 : 0
            if switchOvers.count > index {
                let f = switchOvers[index]
                options.append(LensOption(id: "tele", label: formatZoom(f / base), factor: f, isOptical: true))
                opticalMax = f
            }
        } else if device.position == .back {
            let f = base * 2
            if f <= device.maxAvailableVideoZoomFactor {
                options.append(LensOption(id: "digital2", label: "2", factor: f, isOptical: false))
            }
        }
        return (options, base, opticalMax)
    }

    /// Zoom exprimé comme sur l'app Appareil photo (1 = objectif principal).
    func setZoom(display: CGFloat, animated: Bool = false) {
        sessionQueue.async { [weak self] in
            guard let self, let d = self.activeDevice else { return }
            let maxFactor = min(d.maxAvailableVideoZoomFactor, self.zoomBase * 10)
            let factor = min(max(display * self.zoomBase, d.minAvailableVideoZoomFactor), maxFactor)
            try? d.configure { dev in
                if animated {
                    dev.ramp(toVideoZoomFactor: factor, withRate: 5.5)
                } else {
                    dev.videoZoomFactor = factor
                }
            }
            let shown = factor / self.zoomBase
            let digital = factor > self.opticalMaxFactor + 0.05
            DispatchQueue.main.async {
                self.zoomDisplay = shown
                self.isDigitalZoom = digital
                self.frameEngine.currentDisplayZoom = shown
            }
        }
    }

    func selectLens(_ lens: LensOption) {
        Haptics.select()
        if frameState.isLocked {
            frameState = frameEngine.unlockFrame()
            syncAnalysis()
        }
        setZoom(display: lens.factor / max(zoomBase, 0.001), animated: true)
    }

    /// Valeur de zoom affichée (1 = objectif principal) pour un objectif donné.
    func displayZoom(for lens: LensOption) -> CGFloat {
        lens.factor / max(zoomBase, 0.001)
    }

    func beginPinch() {
        pinchStart = zoomDisplay
        if frameState.isLocked {
            frameState = frameEngine.unlockFrame()
            syncAnalysis()
        }
    }
    func updatePinch(scale: CGFloat) { setZoom(display: pinchStart * scale) }

    // MARK: Modes

    func setMode(_ new: CameraMode) {
        guard new != mode, !isRecording, !isCapturing else { return }
        let availability = capabilities.availability(for: new)
        guard availability.isAvailable else {
            Haptics.warning()
            alert = AppAlert(title: "\(new.rawValue) indisponible", message: availability.reason ?? "Non pris en charge sur cet appareil.")
            return
        }
        Haptics.select()
        mode = new
        Task { @MainActor [weak self] in
            guard let self else { return }
            if new.isVideo { self.audioAllowed = await AVCaptureDevice.requestAccess(for: .audio) }
            let quality = self.videoQuality
            self.sessionQueue.async { [weak self] in self?.applyMode(new, quality: quality) }
        }
    }

    /// À appeler sur `sessionQueue`.
    private func applyMode(_ mode: CameraMode, quality: VideoQuality) {
        guard let device = activeDevice else { return }
        session.beginConfiguration()
        if mode.isVideo {
            let preset = quality.preset
            session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .high
            if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
            if audioAllowed, audioInput == nil,
               let mic = AVCaptureDevice.default(for: .audio),
               let input = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(input) {
                session.addInput(input)
                audioInput = input
            }
        } else {
            if session.outputs.contains(movieOutput) { session.removeOutput(movieOutput) }
            if let a = audioInput { session.removeInput(a); audioInput = nil }
            session.sessionPreset = .photo
        }
        sessionIsVideo = mode.isVideo
        if let dims = device.activeFormat.supportedMaxPhotoDimensions.last, !mode.isVideo {
            photoOutput.maxPhotoDimensions = dims
        }
        session.commitConfiguration()

        if let c = videoDataOutput.connection(with: .video), c.isVideoRotationAngleSupported(90) {
            c.videoRotationAngle = 90
        }

        try? device.configure { d in
            if d.isLowLightBoostSupported {
                d.automaticallyEnablesLowLightBoostWhenAvailable = (mode == .night)
            }
        }
        let caps = DeviceCapabilities.detect(device: device, photoOutput: photoOutput)
        DispatchQueue.main.async { self.capabilities = caps }

        if mode == .macro, let uw = Self.lensOptions(for: device).options.first(where: { $0.id == "uw" }) {
            setZoom(display: uw.factor / max(zoomBase, 0.001))
        }
    }

    func setVideoQuality(_ quality: VideoQuality) {
        guard !isRecording, capabilities.availableVideoQualities.contains(quality) else { return }
        videoQuality = quality
        guard mode.isVideo else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = self.session.canSetSessionPreset(quality.preset) ? quality.preset : .high
            self.session.commitConfiguration()
            if let d = self.activeDevice {
                let caps = DeviceCapabilities.detect(device: d, photoOutput: self.photoOutput)
                DispatchQueue.main.async { self.capabilities = caps }
            }
        }
    }

    func flipCamera() {
        guard !isRecording, !isCapturing else { return }
        Haptics.tap()
        let newPosition: AVCaptureDevice.Position = position == .back ? .front : .back
        position = newPosition
        let wasVideo = mode.isVideo
        let quality = videoQuality
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.configureSession(position: newPosition)
            if wasVideo { self.applyMode(.video, quality: quality) }
        }
    }

    // MARK: Flash, torche, retardateur, format

    func cycleFlash() {
        guard capabilities.hasFlash else {
            toast(position == .front ? "Pas de flash sur la caméra avant." : "Flash indisponible.")
            return
        }
        flash = flash.next
    }

    func toggleTorch() {
        guard capabilities.hasTorch else { toast("Torche indisponible."); return }
        torchOn.toggle()
        let on = torchOn
        perform { [weak self] in
            guard let d = self?.activeDevice, d.hasTorch else { return }
            try d.configure { dev in
                if on { try? dev.setTorchModeOn(level: 1.0) } else { dev.torchMode = .off }
            }
        }
    }

    func cycleTimer() {
        Haptics.tap()
        timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0)
    }

    func cycleAspect() {
        Haptics.tap()
        aspect = aspect.next
        frameState = frameEngine.refreshAspect(aspect, viewSize: frameEngine.viewSize)
    }

    // MARK: LUMEN FRAME

    func toggleLumenFrame() {
        if frameState.mode.isActive {
            disableLumenFrame()
        } else {
            setLumenFrameMode(.auto)
        }
    }

    func setLumenFrameMode(_ newMode: LumenFrameMode) {
        Haptics.select()
        if newMode == .off {
            disableLumenFrame()
            return
        }
        frameEngine.aspect = aspect
        frameEngine.currentDisplayZoom = zoomDisplay
        frameEngine.zoomCapabilities = capabilities.zoom
        frameState = frameEngine.setMode(newMode, timestamp: CACurrentMediaTime())
        analyzer.resetObjectTracker()
        syncTrackSeedCache()
        syncAnalysis()
    }

    func disableLumenFrame() {
        Haptics.tap()
        preLockZoomDisplay = nil
        frameState = frameEngine.disableImmediately()
        analyzer.resetObjectTracker()
        syncTrackSeedCache()
        syncAnalysis()
    }

    /// Verrouille le cadre actuel et déclenche l'Auto Zoom (utilisé par LOCK et au relâchement du redimensionnement).
    func lockLumenFrame() {
        guard frameState.mode.isActive, !frameState.isLocked else { return }
        Haptics.shutter()
        preLockZoomDisplay = zoomDisplay
        let result = frameEngine.lockCurrentFrame(timestamp: CACurrentMediaTime())
        frameState = result.state
        syncTrackSeedCache()
        syncAnalysis()
        if let cmd = result.zoomCommand {
            setZoom(display: cmd.targetDisplayZoom, animated: cmd.animated)
            if cmd.wasClamped {
                toast("Zoom limité aux capacités de l'appareil (\(Self.formatZoom(cmd.targetDisplayZoom))×).")
            }
        }
    }

    /// Réinitialise le zoom vers la valeur avant verrouillage et déverrouille le cadre.
    func resetLumenFrameZoom() {
        guard frameState.mode.isActive else { return }
        Haptics.tap()
        let restoreZoom = preLockZoomDisplay
        preLockZoomDisplay = nil
        frameState = frameEngine.unlockFrame()
        syncTrackSeedCache()
        syncAnalysis()
        if let restoreZoom {
            setZoom(display: restoreZoom, animated: true)
        }
    }

    func toggleLumenFrameLock() {
        guard frameState.mode.isActive else { return }
        if frameState.isLocked {
            Haptics.tap()
            frameState = frameEngine.unlockFrame()
            syncTrackSeedCache()
            syncAnalysis()
        } else {
            lockLumenFrame()
        }
    }

    func updateSmartFrameRect(_ normalizedViewRect: CGRect) {
        guard frameState.mode.isActive else { return }
        frameState = frameEngine.setManualViewfinderRect(normalizedViewRect, timestamp: CACurrentMediaTime())
        if frameState.mode == .track {
            analyzer.resetObjectTracker()
        }
        syncTrackSeedCache()
    }

    func updateViewfinderSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        if frameEngine.viewSize != size || frameEngine.aspect != aspect {
            frameState = frameEngine.refreshAspect(aspect, viewSize: size)
        }
    }

    private func handleSubjectObservation(_ observation: SubjectFrameObservation) {
        guard frameState.mode == .auto || frameState.mode == .track else { return }
        let result = frameEngine.processFrame(
            candidates: observation.candidates,
            imageSize: observation.imageSize,
            timestamp: observation.timestamp
        )
        frameState = result.state
        syncTrackSeedCache()
        if let cmd = result.zoomCommand {
            setZoom(display: cmd.targetDisplayZoom, animated: cmd.animated)
        }
    }

    private func syncTrackSeedCache() {
        let seed = frameEngine.activeTrackingSeedImageRect
        frameSeedLock.lock()
        cachedTrackSeedRect = seed
        frameSeedLock.unlock()
    }

    // MARK: Mise au point et exposition

    func focus(atLayerPoint point: CGPoint) {
        let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        aeafLocked = false
        manualFocus = false
        focusIndicator = FocusIndicator(point: point, locked: false)
        Haptics.tap()
        perform { [weak self] in try self?.focusController.focus(atDevicePoint: devicePoint) }
        scheduleIndicatorHide()
    }

    func lockAEAF(atLayerPoint point: CGPoint) {
        let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        aeafLocked = true
        manualFocus = false
        focusIndicator = FocusIndicator(point: point, locked: true)
        Haptics.shutter()
        perform { [weak self] in try self?.focusController.focus(atDevicePoint: devicePoint) }
        sessionQueue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            do { try self?.focusController.lockAEAF() } catch { self?.report(error) }
        }
    }

    func toggleAEAFLock() {
        Haptics.tap()
        if aeafLocked {
            aeafLocked = false
            perform { [weak self] in try self?.focusController.unlockAEAF() }
        } else {
            aeafLocked = true
            perform { [weak self] in try self?.focusController.lockAEAF() }
            toast("AE/AF verrouillés")
        }
    }

    private func scheduleIndicatorHide() {
        let current = focusIndicator?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self, self.focusIndicator?.id == current, !self.aeafLocked else { return }
            self.focusIndicator = nil
        }
    }

    private func subjectAreaChanged() {
        guard !aeafLocked, !manualFocus else { return }
        focusIndicator = nil
        perform { [weak self] in
            try self?.focusController.setContinuousAutoFocus()
        }
    }

    func setEVBias(_ ev: Double) {
        evBias = ev
        let value = Float(ev)
        perform { [weak self] in try self?.exposure.setBias(value) }
    }

    func setManualExposure(_ on: Bool) {
        guard capabilities.supportsManualExposure || !on else {
            toast("Exposition manuelle indisponible.")
            return
        }
        manualExposure = on
        if on {
            aeafLocked = false
            let currentISO = Double(activeDevice?.iso ?? 100)
            let currentShutter = activeDevice?.exposureDuration.seconds ?? (1.0 / 60.0)
            manualISO = Double(ExposureController.clamp(iso: Float(currentISO), in: capabilities.isoRange))
            let speeds = ExposureController.availableShutterSpeeds(in: capabilities.shutterRange)
            manualShutter = speeds.min(by: { abs($0 - currentShutter) < abs($1 - currentShutter) }) ?? currentShutter
            applyManualExposure()
        } else {
            let bias = Float(evBias)
            perform { [weak self] in
                try self?.exposure.setAutoExposure()
                try self?.exposure.setBias(bias)
            }
        }
    }

    func applyManualExposure() {
        let iso = Float(manualISO)
        let shutter = manualShutter
        perform { [weak self] in try self?.exposure.setManual(iso: iso, shutterSeconds: shutter) }
    }

    func setManualFocus(_ on: Bool) {
        guard capabilities.supportsManualFocus || !on else {
            toast("Mise au point manuelle indisponible.")
            return
        }
        manualFocus = on
        if on {
            aeafLocked = false
            lensPosition = Double(activeDevice?.lensPosition ?? 0.5)
            applyLensPosition()
        } else {
            perform { [weak self] in try self?.focusController.setContinuousAutoFocus() }
        }
    }

    func applyLensPosition() {
        let p = Float(lensPosition)
        perform { [weak self] in try self?.focusController.setManualFocus(lensPosition: p) }
    }

    // MARK: Balance des blancs

    func setWhiteBalance(_ preset: WhiteBalancePreset) {
        guard capabilities.supportsManualWhiteBalance || preset == .auto else {
            toast("Balance des blancs manuelle indisponible.")
            return
        }
        Haptics.select()
        let previous = wbPreset
        wbPreset = preset
        switch preset {
        case .auto:
            perform { [weak self] in try self?.whiteBalance.setAuto() }
        case .custom:
            if previous == .auto, let current = whiteBalance.currentTemperatureAndTint() {
                wbTemperature = Double(current.temperature)
                wbTint = Double(current.tint)
            }
            applyWhiteBalance()
        default:
            wbTemperature = Double(preset.kelvin ?? 5500)
            wbTint = 0
            applyWhiteBalance()
        }
    }

    func setWhiteBalanceCustom(temperature: Double? = nil, tint: Double? = nil) {
        if wbPreset == .auto, let current = whiteBalance.currentTemperatureAndTint() {
            wbTemperature = Double(current.temperature)
            wbTint = Double(current.tint)
        }
        if let temperature { wbTemperature = temperature }
        if let tint { wbTint = tint }
        wbPreset = .custom
        applyWhiteBalance()
    }

    private func applyWhiteBalance() {
        let t = Float(wbTemperature)
        let tint = Float(wbTint)
        perform { [weak self] in try self?.whiteBalance.setManual(temperature: t, tint: tint) }
    }

    // MARK: Déclencheur

    func shutterPressed() {
        if mode.isVideo { toggleRecording(); return }
        if countdown != nil {
            captureTask?.cancel()
            return
        }
        guard !isCapturing else { return }
        isCapturing = true
        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.countdown = nil
                self.isCapturing = false
            }
            if self.timerSeconds > 0 {
                for s in stride(from: self.timerSeconds, to: 0, by: -1) {
                    self.countdown = s
                    Haptics.tap()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                }
                self.countdown = nil
            }
            Haptics.shutter()
            self.shutterFlashToken = UUID()
            await self.performCapture()
        }
    }

    @MainActor
    private func performCapture() async {
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        let heif = (settings?.photoFormat ?? .heif) == .heif && capabilities.supportsHEIF
        let currentMode = mode
        let prioritization: AVCapturePhotoOutput.QualityPrioritization = (currentMode == .night || currentMode == .portrait) ? .quality : .balanced
        let options = PhotoCaptureOptions(preferHEIF: heif, flash: flash, prioritization: prioritization, rotationAngle: angle)
        let aspectSnapshot = aspect
        let toAlbum = settings?.saveToLumenAlbum ?? true
        do {
            let captured = try await captureService.capture(options)
            let isPortrait = currentMode == .portrait
            let processed = try await Task.detached(priority: .userInitiated) {
                try PhotoPostProcessor.process(captured, aspect: aspectSnapshot, portrait: isPortrait)
            }.value
            if isPortrait && !processed.portraitApplied {
                toast("Aucune personne détectée : photo enregistrée sans flou Portrait.")
            }
            try await PhotoLibraryManager.shared.save(photoData: processed.data, isHEIF: processed.isHEIF, addToLumenAlbum: toAlbum)
            Haptics.success()
        } catch {
            Haptics.warning()
            alert = AppAlert(title: "Prise de vue", message: error.localizedDescription)
        }
    }

    // MARK: Vidéo

    private func toggleRecording() {
        if isRecording {
            sessionQueue.async { [weak self] in
                guard let self, self.movieOutput.isRecording else { return }
                self.movieOutput.stopRecording()
            }
            return
        }
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.outputs.contains(self.movieOutput), !self.movieOutput.isRecording else {
                self.report(LumenError.unsupported("L'enregistrement vidéo n'est pas prêt."))
                return
            }
            if let c = self.movieOutput.connection(with: .video), c.isVideoRotationAngleSupported(angle) {
                c.videoRotationAngle = angle
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("lumen-\(UUID().uuidString).mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    private func startRecordingTimer() {
        recordingSeconds = 0
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.recordingSeconds += 1
        }
    }

    // MARK: Utilitaires

    private func perform(_ work: @escaping () throws -> Void) {
        sessionQueue.async { [weak self] in
            do { try work() } catch { self?.report(error) }
        }
    }

    private func report(_ error: Error) {
        DispatchQueue.main.async {
            self.alert = AppAlert(title: "LUMEN", message: error.localizedDescription)
        }
    }

    func toast(_ message: String) {
        DispatchQueue.main.async {
            self.toast = message
            self.toastWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.toast = nil }
            self.toastWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
        }
    }
}

// MARK: - Images du viseur (analyse)

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        analyzer.process(buffer)
    }
}

// MARK: - Enregistrement vidéo

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.isRecording = true
            Haptics.shutter()
            self.startRecordingTimer()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let finishedOK = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
        DispatchQueue.main.async {
            self.isRecording = false
            self.recordingTimer?.invalidate()
            self.recordingTimer = nil
        }
        guard finishedOK else {
            try? FileManager.default.removeItem(at: outputFileURL)
            report(LumenError.captureFailed(error?.localizedDescription ?? "enregistrement interrompu"))
            return
        }
        let toAlbum = self.settings?.saveToLumenAlbum ?? true
        Task {
            do {
                try await PhotoLibraryManager.shared.saveVideo(at: outputFileURL, addToLumenAlbum: toAlbum)
                Haptics.success()
            } catch {
                self.report(error)
            }
            try? FileManager.default.removeItem(at: outputFileURL)
        }
    }
}
