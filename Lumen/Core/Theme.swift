import SwiftUI

/// Identité visuelle LUMEN : noir profond, SF Pro, accent ambré.
enum Theme {
    static let background = Color.black
    static let surface = Color(white: 0.09)
    static let surfaceHigh = Color(white: 0.15)
    static let accent = Color(red: 1.0, green: 0.84, blue: 0.04)
    static let buttonFill = Color(white: 1.0, opacity: 0.12)
    static let ok = Color(red: 0.30, green: 0.85, blue: 0.39)
    static let textPrimary = Color.white
    static let textSecondary = Color(white: 0.62)
    static let danger = Color(red: 1.0, green: 0.33, blue: 0.30)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}

/// Bouton icône fin et discret.
struct IconButton: View {
    let systemName: String
    var active: Bool = false
    var disabled: Bool = false
    var size: CGFloat = 18
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .light))
                .foregroundStyle(active ? Theme.accent : Theme.textPrimary)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.3 : 1)
        .disabled(disabled)
    }
}

/// Curseur LUMEN avec libellé et valeur.
struct LumenSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var format: (Double) -> String = { String(format: "%.2f", $0) }
    var disabled: Bool = false
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(format(value)).font(Theme.font(12, .medium)).foregroundStyle(Theme.accent).monospacedDigit()
            }
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged)
                } else {
                    Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
                }
            }
            .tint(Theme.accent)
        }
        .opacity(disabled ? 0.35 : 1)
        .disabled(disabled)
    }
}
