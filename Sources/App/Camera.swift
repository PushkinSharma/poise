import AVFoundation

struct CameraChoice: Identifiable, Equatable {
    let id: String
    let name: String
}

/// Owns the capture session. All session work happens on `queue`, where frames are delivered too.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Failure: LocalizedError {
        case noCamera, cannotUse(String)

        var errorDescription: String? {
            switch self {
            case .noCamera: return "No camera found"
            case .cannotUse(let name): return "Can't use \(name)"
            }
        }
    }

    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "local.pushkin.FaceMonitor.camera", qos: .utility)
    /// Called on `queue`.
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let output = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?

    static var available: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified
        ).devices
    }

    static var choices: [CameraChoice] {
        available.map { CameraChoice(id: $0.uniqueID, name: $0.localizedName) }
    }

    override init() {
        super.init()
        // Center Stage crops and pans to follow the face, which hides exactly the movement we measure.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false

        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
    }

    struct Source {
        var cameraID: String
        /// Readings are only comparable between frames of the same shape, so this names the calibration.
        var calibrationKey: String
        var focalLength: Double
    }

    /// Call on `queue`.
    func start(preferredID: String?) throws -> Source {
        let devices = Self.available
        guard let device = devices.first(where: { $0.uniqueID == preferredID }) ?? devices.first else {
            stop()
            removeInput()
            throw Failure.noCamera
        }
        // Compare objects, not IDs: replugging a camera yields a new device with the same ID.
        if input?.device !== device { try use(device) }
        guard let format = Self.lightestFormat(of: device) else { throw Failure.cannotUse(device.localizedName) }
        if !session.isRunning {
            // The format sticks only if the device stays locked until the session runs.
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.activeFormat = format
            limitFrameRate(of: device)
            session.startRunning()
        }
        guard session.isRunning else { throw Failure.cannotUse(device.localizedName) }

        let size = format.formatDescription.dimensions
        let isTall = Self.isTall(format)
        return Source(
            cameraID: device.uniqueID,
            calibrationKey: "\(device.uniqueID) \(size.width)x\(size.height)",
            focalLength: isTall ? 1.04 : 1.27
        )
    }

    /// Call on `queue`.
    func stop() {
        if session.isRunning { session.stopRunning() }
    }

    private func use(_ device: AVCaptureDevice) throws {
        let newInput = try AVCaptureDeviceInput(device: device)
        // A new camera needs its own format, which is chosen when the session starts.
        stop()
        session.beginConfiguration()
        removeInput()
        guard session.canAddInput(newInput) else {
            session.commitConfiguration()
            throw Failure.cannotUse(device.localizedName)
        }
        session.addInput(newInput)
        if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
        // Analysis always sees the unmirrored picture. Only the preview and overlay are flipped.
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        session.commitConfiguration()
        input = newInput
    }

    private func removeInput() {
        if let input { session.removeInput(input) }
        input = nil
    }

    /// The smallest format with enough detail. A 4:3 picture is taller, so it shows more of the body.
    private static func lightestFormat(of device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let usable = device.formats.filter { $0.formatDescription.dimensions.height >= 480 }
        let candidates = usable.contains(where: isTall) ? usable.filter(isTall) : usable
        return candidates.min { $0.formatDescription.dimensions.height < $1.formatDescription.dimensions.height }
            ?? device.formats.last
    }

    private static func isTall(_ format: AVCaptureDevice.Format) -> Bool {
        let size = format.formatDescription.dimensions
        return abs(Double(size.width) / Double(size.height) - 4.0 / 3) < 0.05
    }

    /// Call with the device locked.
    private func limitFrameRate(of device: AVCaptureDevice) {
        let target = CMTime(value: 1, timescale: 15)
        guard device.activeFormat.videoSupportedFrameRateRanges.contains(where: {
            $0.minFrameDuration <= target && target <= $0.maxFrameDuration
        }) else { return }
        device.activeVideoMinFrameDuration = target
        device.activeVideoMaxFrameDuration = target
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) { onFrame?(buffer) }
    }
}
