import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var camera: CameraManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Photo") {
                    Picker("Format", selection: $settings.photoFormat) {
                        ForEach(PhotoFormat.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    if settings.photoFormat == .heif && !camera.capabilities.supportsHEIF {
                        Text("HEIF indisponible sur cette caméra : JPEG sera utilisé.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("Classer dans l'album « LUMEN »", isOn: $settings.saveToLumenAlbum)
                    Toggle("Retour haptique", isOn: $settings.hapticsEnabled)
                }
                Section("Assistant IA") {
                    Toggle("Conseils en direct", isOn: $settings.aiAssistantEnabled)
                    CapabilityRow(title: "Analyse Vision (scène, visages, horizon)", availability: .available)
                    CapabilityRow(title: "Apple Intelligence (reformulation)", availability: DeviceCapabilities.foundationModelsAvailability())
                }
                Section("Compatibilité de cet appareil") {
                    let c = camera.capabilities
                    LabeledContent("Modèle", value: DeviceCapabilities.friendlyModelName(c.modelIdentifier))
                    LabeledContent("Plage de zoom", value: "\(CameraManager.formatZoom(c.zoom.minDisplayZoom))× – \(CameraManager.formatZoom(c.zoom.hardwareMaxDisplayZoom))× (optique max \(CameraManager.formatZoom(c.zoom.maxOpticalDisplayZoom))×)")
                    CapabilityRow(title: "Ultra grand-angle", availability: c.hasUltraWide ? .available : .unavailable(reason: "Absent de cet appareil"))
                    CapabilityRow(title: "Téléobjectif", availability: c.hasTelephoto ? .available : .unavailable(reason: "Absent : le zoom 2× est numérique"))
                    CapabilityRow(title: "Flash / torche", availability: c.hasFlash ? .available : .unavailable(reason: "Indisponible sur cette caméra"))
                    CapabilityRow(title: "Mise au point manuelle", availability: c.supportsManualFocus ? .available : .unavailable(reason: "Non prise en charge"))
                    CapabilityRow(title: "Exposition manuelle (ISO \(Int(c.isoRange.lowerBound))–\(Int(c.isoRange.upperBound)))",
                                  availability: c.supportsManualExposure ? .available : .unavailable(reason: "Non prise en charge"))
                    CapabilityRow(title: "Balance des blancs manuelle", availability: c.supportsManualWhiteBalance ? .available : .unavailable(reason: "Non prise en charge"))
                    CapabilityRow(title: "HEIF", availability: c.supportsHEIF ? .available : .unavailable(reason: "Non pris en charge"))
                    CapabilityRow(title: "Vidéo 4K", availability: c.supports4KVideo ? .available : .unavailable(reason: "Non prise en charge"))
                    ForEach(CameraMode.allCases) { mode in
                        CapabilityRow(title: "Mode \(mode.rawValue)", availability: c.availability(for: mode))
                    }
                }
                Section("À propos") {
                    Text("LUMEN fonctionne entièrement sur l'appareil : aucun compte, aucune publicité, aucune transmission de photos.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("Portrait : flou d'arrière-plan logiciel (segmentation des personnes). Nuit : qualité maximale et amplification en basse lumière fournies par iOS. LUMEN FRAME : détection et suivi locaux via Vision ; le zoom numérique recadre sans améliorer la résolution optique.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("OK") { dismiss() }.tint(Theme.accent) }
            }
        }
    }
}

struct CapabilityRow: View {
    let title: String
    let availability: Availability

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Image(systemName: availability.isAvailable ? "checkmark" : "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(availability.isAvailable ? Theme.accent : Theme.textSecondary)
            }
            if let reason = availability.reason {
                Text(reason).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}
