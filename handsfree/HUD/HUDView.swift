import SwiftUI

struct HUDView: View {
    let model: HUDModel

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            pill
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: model.state)
    }

    @ViewBuilder
    private var pill: some View {
        switch model.state {
        case .hidden:
            EmptyView()
        case .listening:
            listening
        case .processing:
            capsule {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("Cleaning up…")
            }
        case .inserted:
            capsule {
                Image(systemName: "checkmark")
                    .foregroundStyle(Theme.pillGreen)
                Text("Inserted")
            }
        case .notice(let message):
            capsule {
                Text(message)
            }
        case .error(let message, let action):
            capsule {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(Theme.amber)
                Text(message)
                    .lineLimit(1)
                if let action {
                    Button(action.label) { model.onAction?(action) }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.white, in: Capsule())
                        .padding(.leading, 12)
                }
            }
        }
    }

    private var listening: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Theme.recordRed)
                    .frame(width: 10, height: 10)
                Waveform(levels: model.levels)
                Text(model.transcript.isEmpty ? "Listening…" : model.transcript)
                    .foregroundStyle(.white.opacity(model.transcript.isEmpty ? 0.55 : 0.85))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimelineView(.periodic(from: model.startedAt, by: 1)) { context in
                    Text(Self.elapsed(from: model.startedAt, to: context.date))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            Text("Tap \(model.triggerSymbol) to stop · Esc to cancel")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .frame(width: 500)
        .background(Theme.pill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func capsule(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10) {
            content()
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(Theme.pill, in: Capsule())
    }

    private static func elapsed(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct Waveform: View {
    let levels: [Float]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(.white)
                    .frame(width: 3, height: 4 + CGFloat(levels[index]) * 18)
            }
        }
        .frame(height: 22)
        .animation(.linear(duration: 0.08), value: levels)
    }
}
