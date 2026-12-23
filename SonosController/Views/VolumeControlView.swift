import SwiftUI

struct VolumeControlView: View {
    @Binding var volume: Double
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: volumeIconName)
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                .animation(.default, value: volumeIconName)
                .frame(width: 20)

            Slider(value: $volume, in: 0...100) { editing in
                onEditingChanged(editing)
            }
            .accessibilityLabel("音量")

            Text(Int(volume.rounded()), format: .percent)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 38, alignment: .trailing)
        }
    }

    private var volumeIconName: String {
        switch volume {
        case ..<1:
            "speaker.slash.fill"
        case ..<35:
            "speaker.wave.1.fill"
        case ..<70:
            "speaker.wave.2.fill"
        default:
            "speaker.wave.3.fill"
        }
    }
}

#if DEBUG
#Preview("音量控制") {
    @Previewable @State var volume: Double = 48

    VolumeControlView(volume: $volume, onEditingChanged: { _ in })
        .padding(24)
        #if os(macOS)
        .frame(width: 360)
        #endif
}
#endif
