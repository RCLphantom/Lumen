import AVFoundation

struct CapturedPhoto {
    var data: Data
    var isHEIF: Bool
}

struct PhotoCaptureOptions {
    var preferHEIF: Bool
    var flash: FlashOption
    var prioritization: AVCapturePhotoOutput.QualityPrioritization
    var rotationAngle: CGFloat
}

/// Prise de photo (AVCapturePhotoOutput) exposée sous forme `async`.
final class PhotoCaptureService: NSObject, AVCapturePhotoCaptureDelegate {
    private let output: AVCapturePhotoOutput
    private let queue: DispatchQueue
    private var continuation: CheckedContinuation<CapturedPhoto, Error>?
    private var usedHEIF = false

    init(output: AVCapturePhotoOutput, queue: DispatchQueue) {
        self.output = output
        self.queue = queue
        super.init()
    }

    func capture(_ options: PhotoCaptureOptions) async throws -> CapturedPhoto {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard self.continuation == nil else {
                    cont.resume(throwing: LumenError.busy)
                    return
                }
                self.continuation = cont
                let settings = self.makeSettings(options)
                if let connection = self.output.connection(with: .video),
                   connection.isVideoRotationAngleSupported(options.rotationAngle) {
                    connection.videoRotationAngle = options.rotationAngle
                }
                self.output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    private func makeSettings(_ o: PhotoCaptureOptions) -> AVCapturePhotoSettings {
        let settings: AVCapturePhotoSettings
        if o.preferHEIF, output.availablePhotoCodecTypes.contains(.hevc) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            usedHEIF = true
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            usedHEIF = false
        }
        if output.supportedFlashModes.contains(o.flash.avMode) {
            settings.flashMode = o.flash.avMode
        }
        let maxPrio = output.maxPhotoQualityPrioritization
        settings.photoQualityPrioritization = o.prioritization.rawValue <= maxPrio.rawValue ? o.prioritization : maxPrio
        let dims = output.maxPhotoDimensions
        if dims.width > 0 { settings.maxPhotoDimensions = dims }
        return settings
    }

    private func finish(_ result: Result<CapturedPhoto, Error>) {
        queue.async {
            guard let cont = self.continuation else { return }
            self.continuation = nil
            cont.resume(with: result)
        }
    }

    // MARK: AVCapturePhotoCaptureDelegate

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            finish(.failure(LumenError.captureFailed(error.localizedDescription)))
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            finish(.failure(LumenError.noData))
            return
        }
        let heif = usedHEIF
        finish(.success(CapturedPhoto(data: data, isHEIF: heif)))
    }
}
