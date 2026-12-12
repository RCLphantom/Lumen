import SwiftUI

/// Panneau secondaire des réglages professionnels (exposition, mise au point, balance des blancs, aides).
struct ProPanel: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings
    @State private var tab: Tab = .exposure

    enum Tab: String, CaseIterable, Identifiable {
        case exposure = "EXPO", focus = "NET", whiteBalance = "BDB", aids = "AIDES"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 22) {
                ForEach(Tab.allCases) { t in
                    Button { Haptics.select(); withAnimation(.easeInOut(duration: 0.15)) { tab = t } } label: {
                        Text(t.rawValue).font(Theme.font(11, .bold)).tracking(1)
                            .foregroundStyle(tab == t ? Theme.accent : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    switch tab {
                    case .exposure: ExposureTab()
                    case .focus: FocusTab()
                    case .whiteBalance: WhiteBalanceTab()
                    case .aids: AidsTab()
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .frame(height: 176)
        .padding(.top, 6)
        .background(Theme.surface.opacity(0.95))
    }
}

// MARK: - Exposition

private struct ExposureTab: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        let caps = camera.capabilities
        let evRange = Double(max(caps.biasRange.lowerBound, -3))...Double(min(caps.biasRange.upperBound, 3))
        let speeds = ExposureController.availableShutterSpeeds(in: caps.shutterRange)

        LumenSlider(title: "Compensation EV",
                    value: Binding(get: { camera.evBias }, set: { camera.setEVBias($0) }),
                    range: evRange, step: 1.0 / 3.0,
                    format: { String(format: "%+.1f EV", $0) },
                    disabled: camera.manualExposure)

        Toggle(isOn: Binding(get: { camera.manualExposure }, set: { camera.setManualExposure($0) })) {
            Text("ISO et vitesse manuels").font(Theme.font(13))
        }
        .tint(Theme.accent)
        .disabled(!caps.supportsManualExposure)

        if !caps.supportsManualExposure {
            Text("Exposition manuelle non disponible sur cette caméra.").font(Theme.font(11)).foregroundStyle(Theme.textSecondary)
        }

        if camera.manualExposure {
            LumenSlider(title: "ISO",
                        value: Binding(get: { camera.manualISO }, set: { camera.manualISO = $0; camera.applyManualExposure() }),
                        range: Double(caps.isoRange.lowerBound)...Double(caps.isoRange.upperBound),
                        format: { "\(Int($0))" })
            LumenSlider(title: "Vitesse",
                        value: Binding(
                            get: { Double(nearestIndex(speeds, to: camera.manualShutter)) },
                            set: {
                                let i = max(0, min(speeds.count - 1, Int($0.rounded())))
                                camera.manualShutter = speeds[i]
                                camera.applyManualExposure()
                            }),
                        range: 0...Double(max(1, speeds.count - 1)), step: 1,
                        format: { ExposureController.shutterLabel(speeds[max(0, min(speeds.count - 1, Int($0.rounded())))]) })
        }
    }

    private func nearestIndex(_ speeds: [Double], to value: Double) -> Int {
        speeds.indices.min(by: { abs(speeds[$0] - value) < abs(speeds[$1] - value) }) ?? 0
    }
}

// MARK: - Mise au point

private struct FocusTab: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let caps = camera.capabilities
        Toggle(isOn: Binding(get: { camera.manualFocus }, set: { camera.setManualFocus($0) })) {
            Text("Mise au point manuelle").font(Theme.font(13))
        }
        .tint(Theme.accent)
        .disabled(!caps.supportsManualFocus)

        if !caps.supportsManualFocus {
            Text("Non disponible sur cette caméra.").font(Theme.font(11)).foregroundStyle(Theme.textSecondary)
        }
        if camera.manualFocus {
            LumenSlider(title: "Proche  ↔  Infini",
                        value: Binding(get: { camera.lensPosition }, set: { camera.lensPosition = $0; camera.applyLensPosition() }),
                        range: 0...1, format: { String(format: "%.2f", $0) })
        }
        Toggle("Focus peaking (bords nets en rouge)", isOn: $settings.showPeaking).font(Theme.font(13)).tint(Theme.accent)
        Toggle("Verrouillage AE/AF", isOn: Binding(get: { camera.aeafLocked }, set: { _ in camera.toggleAEAFLock() }))
            .font(Theme.font(13)).tint(Theme.accent)
    }
}

// MARK: - Balance des blancs

private struct WhiteBalanceTab: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        let supported = camera.capabilities.supportsManualWhiteBalance
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(WhiteBalancePreset.allCases) { p in
                    Button { camera.setWhiteBalance(p) } label: {
                        Text(p.rawValue).font(Theme.font(12, .medium))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .foregroundStyle(camera.wbPreset == p ? Color.black : Theme.textPrimary)
                            .background(Capsule().fill(camera.wbPreset == p ? Theme.accent : Theme.surfaceHigh))
                    }
                    .buttonStyle(.plain)
                    .opacity(supported || p == .auto ? 1 : 0.35)
                }
            }
        }
        LumenSlider(title: "Température",
                    value: Binding(get: { camera.wbTemperature }, set: { camera.setWhiteBalanceCustom(temperature: $0) }),
                    range: 2000...10000, step: 50, format: { "\(Int($0)) K" }, disabled: !supported)
        LumenSlider(title: "Teinte",
                    value: Binding(get: { camera.wbTint }, set: { camera.setWhiteBalanceCustom(tint: $0) }),
                    range: -150...150, step: 1, format: { String(format: "%+.0f", $0) }, disabled: !supported)
        if !supported {
            Text("Balance des blancs manuelle non disponible sur cette caméra.").font(Theme.font(11)).foregroundStyle(Theme.textSecondary)
        }
    }
}

// MARK: - Aides

private struct AidsTab: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Toggle("Grille de composition", isOn: $settings.showGrid).tint(Theme.accent).font(Theme.font(13))
        Toggle("Niveau horizontal / vertical", isOn: $settings.showLevel).tint(Theme.accent).font(Theme.font(13))
        Toggle("Histogramme", isOn: $settings.showHistogram).tint(Theme.accent).font(Theme.font(13))
        Toggle("Zones surexposées", isOn: $settings.showZebra).tint(Theme.accent).font(Theme.font(13))
        Toggle("Assistant photo IA", isOn: $settings.aiAssistantEnabled).tint(Theme.accent).font(Theme.font(13))

        if camera.mode.isVideo {
            HStack {
                Text("Qualité vidéo").font(Theme.font(13))
                Spacer()
                Picker("", selection: Binding(get: { camera.videoQuality }, set: { camera.setVideoQuality($0) })) {
                    ForEach(camera.capabilities.availableVideoQualities) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 180)
            }
            .disabled(camera.isRecording)
        }
    }
}
