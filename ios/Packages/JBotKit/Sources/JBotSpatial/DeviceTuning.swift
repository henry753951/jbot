import AVFoundation

/// Applies `ImageTuning` to a capture device, the same way for ARKit's
/// configurable device and for camera mode. Every value is checked against the
/// device first: out-of-range values raise Objective-C exceptions, not errors.
enum DeviceTuning {
    static func capabilities(of device: AVCaptureDevice) -> TuningCapabilities {
        let format = device.activeFormat
        let shortest = max(format.minExposureDuration.seconds, 1.0 / 8000)
        let longest = min(format.maxExposureDuration.seconds, 1.0 / 30)
        return TuningCapabilities(
            exposureBias: device.minExposureTargetBias ... device.maxExposureTargetBias,
            shutter: shortest ... max(shortest, longest),
            shutterPriority: shutterPrioritySupport(of: device),
            lockedWhiteBalance: device.isLockingWhiteBalanceWithCustomDeviceGainsSupported,
            lockedFocus: device.isLockingFocusWithCustomLensPositionSupported,
        )
    }

    /// Applies `tuning` and returns what could not be applied as asked, for
    /// the user; nil when everything was.
    static func apply(_ tuning: ImageTuning, to device: AVCaptureDevice) -> String? {
        do {
            try device.lockForConfiguration()
        } catch {
            return String(localized: "The camera is busy; settings were not applied.")
        }
        defer { device.unlockForConfiguration() }
        let exposureNote = applyExposure(tuning.exposure, to: device)
        applyWhiteBalance(tuning.whiteBalance, to: device)
        applyFocus(tuning.focus, to: device)
        return exposureNote
    }

    /// Short description of the device's current modes, for logs.
    static func describe(_ device: AVCaptureDevice) -> String {
        """
        exposure \(device.exposureMode.rawValue) \(Int(1 / device.exposureDuration.seconds))⁻¹ s \
        ISO \(Int(device.iso)) bias \(device.exposureTargetBias), \
        white balance \(device.whiteBalanceMode.rawValue), \
        focus \(device.focusMode.rawValue) lens \(device.lensPosition)
        """
    }

    private static func shutterPrioritySupport(of device: AVCaptureDevice) -> ShutterPrioritySupport {
        guard device.isExposureModeSupported(.custom) else { return .unavailable }
        if #available(iOS 27, *) {
            let probe = CMTime(seconds: 1.0 / 500, preferredTimescale: 1_000_000)
            if device.activeFormat.supportsExposureModeCustom(
                lensAperture: AVCaptureDevice.currentLensAperture,
                duration: probe,
                iso: AVCaptureDevice.autoISO,
            ) {
                return .native
            }
        }
        return .fixedISO
    }

    private static func applyExposure(_ exposure: ExposureSettings, to device: AVCaptureDevice) -> String? {
        var note: String?
        switch exposure.mode {
        case .auto:
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
        case .shutterPriority:
            let range = capabilities(of: device).shutter
            let duration = CMTime(
                seconds: min(max(exposure.shutter, range.lowerBound), range.upperBound),
                preferredTimescale: 1_000_000,
            )
            switch shutterPrioritySupport(of: device) {
            case .native:
                if #available(iOS 27, *) {
                    device.setExposureModeCustom(duration: duration, iso: AVCaptureDevice.autoISO)
                }
            case .fixedISO:
                // Keep today's brightness: exposure is ISO times duration.
                let format = device.activeFormat
                let scaled = device.iso * Float(device.exposureDuration.seconds / duration.seconds)
                let iso = min(max(scaled, format.minISO), format.maxISO)
                device.setExposureModeCustom(duration: duration, iso: iso)
                note = String(localized: "Shutter priority needs iOS 27; ISO is fixed at \(Int(iso)).")
            case .unavailable:
                note = String(localized: "This camera cannot fix the shutter speed.")
            }
        }
        let bias = min(max(exposure.bias, device.minExposureTargetBias), device.maxExposureTargetBias)
        device.setExposureTargetBias(bias)
        return note
    }

    private static func applyWhiteBalance(_ whiteBalance: WhiteBalanceSetting, to device: AVCaptureDevice) {
        switch whiteBalance {
        case .auto:
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        case .locked:
            if device.isWhiteBalanceModeSupported(.locked) {
                device.whiteBalanceMode = .locked
            }
        case let .preset(preset):
            guard device.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            // Through gains rather than the iOS 26 temperature-and-tint lock, so
            // they can be clamped to the device's range instead of raising.
            let gains = device.deviceWhiteBalanceGains(for: preset.temperatureAndTint)
            device.setWhiteBalanceModeLocked(with: clamped(gains, max: device.maxWhiteBalanceGain))
        }
    }

    private static func applyFocus(_ focus: FocusSetting, to device: AVCaptureDevice) {
        switch focus {
        case .auto:
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        case let .locked(lensPosition):
            if device.isLockingFocusWithCustomLensPositionSupported {
                device.setFocusModeLocked(lensPosition: min(max(lensPosition, 0), 1))
            }
        }
    }

    private static func clamped(_ gains: AVCaptureDevice.WhiteBalanceGains, max: Float) -> AVCaptureDevice
        .WhiteBalanceGains
    {
        AVCaptureDevice.WhiteBalanceGains(
            redGain: min(Swift.max(gains.redGain, 1), max),
            greenGain: min(Swift.max(gains.greenGain, 1), max),
            blueGain: min(Swift.max(gains.blueGain, 1), max),
        )
    }
}

extension WhiteBalancePreset {
    var temperatureAndTint: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues {
        switch self {
        case .daylight: .daylight
        case .cloudy: .cloudy
        case .shade: .shadow
        case .tungsten: .tungsten
        case .fluorescent: .fluorescent
        }
    }
}
