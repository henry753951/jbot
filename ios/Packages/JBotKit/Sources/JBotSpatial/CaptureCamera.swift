import AVFoundation
import os

/// Where camera-mode frames go: the session bridge, which numbers them and
/// fans them out next to ARKit's.
protocol CaptureFrameSink: Sendable {
    func yieldCaptureFrame(_ image: CVReadOnlyPixelBuffer, intrinsics: simd_float3x3?, capturedAt: Date)
}

/// What camera mode reports back after configuring a lens.
struct CaptureConfiguration: Equatable, Sendable {
    var formats: [VideoFormatOption]
    var tuning: TuningCapabilities
    var zoom: ClosedRange<Double>
    var supportsLowLatencyStabilization: Bool
    var tuningNote: String?
}

enum CaptureCameraError: Error {
    case noCamera
    case cannotAddInput
    case cannotAddOutput
}

/// Camera mode's `AVCaptureSession`: one back camera chosen by `LensOption`,
/// full-range 420 frames in the sensor's orientation like ARKit's, delivered to
/// a `CaptureFrameSink`. Never runs while ARKit does.
///
/// An actor on the capture queue, so every `AVCaptureDevice` call and the frame
/// callbacks share one serial queue.
actor CaptureCamera {
    nonisolated let queue = DispatchSerialQueue(label: "JBotSpatial.CaptureCamera", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let delegate: CaptureFrameDelegate
    private var input: AVCaptureDeviceInput?
    private var applied: CaptureCameraSettings?
    private let logger = Logger(subsystem: "JBotSpatial", category: "CaptureCamera")

    init(sink: some CaptureFrameSink) {
        delegate = CaptureFrameDelegate(sink: sink)
    }

    /// Back cameras offered for camera mode, widest first, with lens pill titles.
    nonisolated static func lenses() -> [LensOption] {
        let devices = discovery().devices
        let wideFocalLength = devices.first { $0.deviceType == .builtInWideAngleCamera }?.nominalFocalLengthIn35mmFilm
        let physical = devices.filter { !$0.isVirtualDevice }
            .sorted { $0.nominalFocalLengthIn35mmFilm < $1.nominalFocalLengthIn35mmFilm }
            .map { device in
                LensOption(
                    id: device.deviceType.rawValue,
                    title: zoomTitle(device.nominalFocalLengthIn35mmFilm / (wideFocalLength ?? 0)),
                    isVirtual: false,
                )
            }
        let virtual = devices.filter(\.isVirtualDevice).map { device in
            LensOption(id: device.deviceType.rawValue, title: virtualTitle(device.deviceType), isVirtual: true)
        }
        return physical + virtual
    }

    /// Opens the lens and starts delivering frames.
    func start(_ settings: CaptureCameraSettings) throws -> CaptureConfiguration {
        if !session.outputs.contains(output) {
            output
                .videoSettings =
                [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(delegate, queue: queue)
            guard session.canAddOutput(output) else { throw CaptureCameraError.cannotAddOutput }
            session.addOutput(output)
        }
        let configuration = try configure(settings)
        let started = ContinuousClock.now
        session.startRunning()
        logger.info("Capture session running after \(ContinuousClock.now - started)")
        return configuration
    }

    func stop() {
        session.stopRunning()
        applied = nil
        logger.info("Capture session stopped")
    }

    /// Applies changed settings: a new lens or format reconfigures the
    /// session; tuning, zoom and stabilisation apply in place.
    func apply(_ settings: CaptureCameraSettings) throws -> CaptureConfiguration {
        try configure(settings)
    }

    /// Focuses and meters at a normalized point in the sensor's orientation,
    /// the coordinate space of `focusPointOfInterest`.
    func focus(at point: CGPoint) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported {
            if device.isFocusRectOfInterestSupported {
                device.focusRectOfInterest = device.defaultRectForFocusPoint(ofInterest: point)
            } else {
                device.focusPointOfInterest = point
            }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        }
        if device.isExposurePointOfInterestSupported {
            if device.isExposureRectOfInterestSupported {
                device.exposureRectOfInterest = device.defaultRectForExposurePoint(ofInterest: point)
            } else {
                device.exposurePointOfInterest = point
            }
            if device.exposureMode != .custom, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
        }
    }

    private func configure(_ settings: CaptureCameraSettings) throws -> CaptureConfiguration {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if applied?.lensID != settings.lensID || input == nil {
            try open(lensID: settings.lensID)
        }
        guard let device = input?.device else { throw CaptureCameraError.noCamera }
        let formats = Self.formatOptions(of: device)
        if applied?.formatID != settings.formatID || applied?.lensID != settings.lensID {
            select(settings.formatID, formats: formats, on: device)
        }
        let note = DeviceTuning.apply(settings.tuning, to: device)
        let zoom = zoomRange(of: device)
        let multiplier = Double(device.displayVideoZoomFactorMultiplier)
        if (try? device.lockForConfiguration()) != nil {
            let shown = min(max(settings.zoom, zoom.lowerBound), zoom.upperBound)
            device.videoZoomFactor = CGFloat(shown / multiplier)
            device.unlockForConfiguration()
        }
        let stabilization = device.activeFormat.isVideoStabilizationModeSupported(.lowLatency)
        if let connection = output.connection(with: .video) {
            connection.preferredVideoStabilizationMode = settings.stabilizes && stabilization ? .lowLatency : .off
            // Intrinsics are only delivered without stabilisation.
            connection.isCameraIntrinsicMatrixDeliveryEnabled = connection.isCameraIntrinsicMatrixDeliverySupported
                && connection.preferredVideoStabilizationMode == .off
        }
        applied = settings
        logger.info("""
        Camera mode on \(device.localizedName) \(device.activeFormat.formatDescription.dimensions.width)x\
        \(device.activeFormat.formatDescription.dimensions.height); \(DeviceTuning.describe(device))
        """)
        return CaptureConfiguration(
            formats: formats,
            tuning: DeviceTuning.capabilities(of: device),
            zoom: zoom,
            supportsLowLatencyStabilization: stabilization,
            tuningNote: note,
        )
    }

    private func open(lensID: String?) throws {
        let devices = Self.discovery().devices
        let wanted = lensID.map(AVCaptureDevice.DeviceType.init(rawValue:)) ?? .builtInWideAngleCamera
        guard let device = devices.first(where: { $0.deviceType == wanted })
            ?? devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
        else { throw CaptureCameraError.noCamera }
        if let input {
            session.removeInput(input)
        }
        let newInput = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(newInput) else { throw CaptureCameraError.cannotAddInput }
        session.addInput(newInput)
        input = newInput
    }

    private func select(_ formatID: String?, formats: [VideoFormatOption], on device: AVCaptureDevice) {
        let option = formats.first { $0.id == formatID } ?? Self.defaultFormat(in: formats)
        guard let option,
              let format = device.formats.first(where: { Self.option(for: $0)?.id == option.id }),
              (try? device.lockForConfiguration()) != nil
        else { return }
        device.activeFormat = format
        let duration = CMTime(value: 1, timescale: CMTimeScale(option.framesPerSecond))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        device.unlockForConfiguration()
    }

    /// Shown zoom, from the widest the device allows to ten times that.
    private func zoomRange(of device: AVCaptureDevice) -> ClosedRange<Double> {
        let multiplier = Double(device.displayVideoZoomFactorMultiplier)
        let lower = Double(device.minAvailableVideoZoomFactor)
        let upper = min(Double(device.maxAvailableVideoZoomFactor), lower * 10)
        return lower * multiplier ... upper * multiplier
    }

    private nonisolated static func discovery() -> AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [
                .builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera,
                .builtInDualWideCamera, .builtInDualCamera, .builtInTripleCamera,
            ],
            mediaType: .video,
            position: .back,
        )
    }

    /// One option per size and frame rate among the device's full-range 420
    /// formats of at least 1280 pixels, largest first.
    static func formatOptions(of device: AVCaptureDevice) -> [VideoFormatOption] {
        var seen = Set<String>()
        return device.formats.compactMap(option(for:))
            .filter { $0.width >= 1280 && seen.insert($0.id).inserted }
            .sorted { ($0.width, $0.framesPerSecond) > ($1.width, $1.framesPerSecond) }
    }

    private static func option(for format: AVCaptureDevice.Format) -> VideoFormatOption? {
        guard CMFormatDescriptionGetMediaSubType(format.formatDescription) ==
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max()
        else { return nil }
        let dimensions = format.formatDescription.dimensions
        return VideoFormatOption(
            width: Int(dimensions.width),
            height: Int(dimensions.height),
            framesPerSecond: Int(fps.rounded()),
            supportsHDR: format.isVideoHDRSupported,
        )
    }

    private static func defaultFormat(in formats: [VideoFormatOption]) -> VideoFormatOption? {
        formats.first { $0.width == 1920 && $0.height == 1440 } ?? formats.first { $0.width == 1920 } ?? formats.first
    }

    private nonisolated static func zoomTitle(_ ratio: Float) -> String {
        guard ratio.isFinite, ratio > 0 else { return "1×" }
        if ratio < 0.95 {
            return "\((ratio * 10).rounded() / 10)×".replacingOccurrences(of: "0.", with: ".")
        }
        return "\(Int(ratio.rounded()))×"
    }

    private nonisolated static func virtualTitle(_ type: AVCaptureDevice.DeviceType) -> String {
        switch type {
        case .builtInTripleCamera: String(localized: "Auto")
        case .builtInDualWideCamera: String(localized: "Auto 0.5–1×")
        case .builtInDualCamera: String(localized: "Auto 1×+")
        default: String(localized: "Auto")
        }
    }
}

/// Turns sample buffers into frames for the sink, on the capture queue.
private final class CaptureFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
    private let sink: any CaptureFrameSink

    init(sink: some CaptureFrameSink) {
        self.sink = sink
    }

    func captureOutput(_: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from _: AVCaptureConnection) {
        guard let buffer = sampleBuffer.imageBuffer else { return }
        // The output hands the buffer over; nothing else in the app holds it.
        nonisolated(unsafe) let image = buffer
        // Sample times are on the session's clock, which on iOS is the host clock.
        let age = CMClockGetTime(CMClockGetHostTimeClock()).seconds - sampleBuffer.presentationTimeStamp.seconds
        sink.yieldCaptureFrame(
            CVReadOnlyPixelBuffer(unsafeBuffer: image),
            intrinsics: Self.intrinsics(of: sampleBuffer),
            capturedAt: Date(timeIntervalSinceNow: -age),
        )
    }

    private static func intrinsics(of sampleBuffer: CMSampleBuffer) -> simd_float3x3? {
        guard let data = CMGetAttachment(
                  sampleBuffer,
                  key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                  attachmentModeOut: nil,
              ) as? Data,
              data.count == MemoryLayout<simd_float3x3>.size
        else { return nil }
        return data.withUnsafeBytes { $0.loadUnaligned(as: simd_float3x3.self) }
    }
}
