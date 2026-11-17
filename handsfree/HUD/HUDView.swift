import SwiftUI

/// The recording pill: rises from above the Dock, cancel on the far left, Done on the far right.
struct HUDView: View {
    let model: HUDModel

    private static let height: CGFloat = 36
    private static let circle: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if model.state != .hidden {
                pill
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
        .foregroundStyle(Theme.ink)
        .animation(.spring(duration: 0.25), value: model.state)
    }

    private var pill: some View {
        HStack(spacing: 8) {
            content
        }
        .padding(.horizontal, 5)
        .frame(height: Self.height)
        .background(fill, in: Capsule())
        .overlay(Capsule().strokeBorder(border, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private var fill: Color {
        switch model.state {
        case .inserted: Theme.butter
        case .copied, .error: Theme.peach
        default: Theme.cream
        }
    }

    private var border: Color {
        switch model.state {
        case .copied, .error: Theme.peach
        default: Theme.butter
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .hidden:
            EmptyView()
        case .listening:
            listening
        case .processing(let long):
            badge(Theme.butter) { Image(systemName: "sparkle") }
            if long {
                TidyProgress(model: model)
                chip("Paste now") { model.onPasteNow?() }
            } else {
                Text("Tidying…").padding(.trailing, 12)
            }
        case .inserted:
            badge(.white) { Image(systemName: "checkmark") }
            Text("Added").padding(.trailing, 12)
        case .notice(let message):
            Text(message).padding(.horizontal, 12)
        case .copied(let action):
            badge(.white) { Image(systemName: "clipboard") }
            Text("Copied, paste with ⌘V").padding(.trailing, action == nil ? 12 : 0)
            actionChip(action)
        case .error(let message, let action):
            badge(.white) { Image(systemName: "exclamationmark") }
            Text(message).lineLimit(1).padding(.trailing, action == nil ? 12 : 0)
            actionChip(action)
        }
    }

    // MARK: Listening

    @ViewBuilder
    private var listening: some View {
        Button { model.onCancel?() } label: {
            badge(Theme.creamDeep) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
        }
        .buttonStyle(.plain)
        .help("Cancel (Esc)")

        badge(model.isSilent ? Theme.butterPale : Theme.butter) { LogoBars() }

        ZStack {
            if model.isSilent {
                BreathingDots().transition(.opacity)
            } else {
                Beads(levels: model.levels).transition(.opacity)
            }
        }
        .frame(width: 96, height: Self.circle)
        .animation(.easeInOut(duration: 0.2), value: model.isSilent)

        if model.showsWords, !model.transcript.isEmpty {
            Text(model.transcript)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: 170, alignment: .leading)
        }

        chip("Done") { model.onDone?() }
    }

    // MARK: Pieces

    private func badge(_ color: Color, @ViewBuilder _ symbol: () -> some View) -> some View {
        Circle()
            .fill(color)
            .frame(width: Self.circle, height: Self.circle)
            .overlay(symbol().font(.system(size: 12, weight: .semibold)))
            .contentShape(Circle())
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: Self.circle)
                .background(Theme.ink, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func actionChip(_ action: HUDAction?) -> some View {
        if let action {
            chip(action.label) { model.onAction?(action) }
        }
    }
}

/// The app's three-bar mark.
private struct LogoBars: View {
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach([7.0, 12.0, 9.0], id: \.self) { height in
                Capsule().fill(Theme.ink).frame(width: 2.5, height: height)
            }
        }
    }
}

/// Seven beads whose sizes follow the voice.
private struct Beads: View {
    let levels: [Float]

    /// The middle beads move most. Amber and ink alternate as in the mark.
    private static let weights: [CGFloat] = [0.3, 0.6, 1, 0.7, 1, 0.6, 0.3]
    private static let amber: Set<Int> = [2, 4]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                let size = 5 + min(CGFloat(levels[index]), 1) * Self.weights[index % Self.weights.count] * 11
                Circle()
                    .fill(Self.amber.contains(index) ? Theme.deepYellow : Theme.ink)
                    .frame(width: size, height: size)
            }
        }
        .animation(.spring(duration: 0.18), value: levels)
    }
}

/// Three amber dots that breathe one after another while the speaker pauses.
private struct BreathingDots: View {
    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = sin(time * 2.4 - Double(index) * 0.9)
                    Circle()
                        .fill(Theme.deepYellow)
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * (phase + 1) / 2)
                        .scaleEffect(0.85 + 0.15 * (phase + 1) / 2)
                }
            }
        }
    }
}

/// Long texts: a line that changes as time passes and a bar that fills toward the estimate.
private struct TidyProgress: View {
    let model: HUDModel

    private static let lines = ["Fixing repeats…", "Adding punctuation…", "Almost there…"]

    var body: some View {
        TimelineView(.periodic(from: model.tidyStartedAt, by: 0.1)) { context in
            let elapsed = context.date.timeIntervalSince(model.tidyStartedAt)
            // An estimate from the word count: it slows down as it nears the end and never finishes early.
            let progress = min(0.95, 1 - exp(-1.6 * elapsed / max(model.tidyEstimate, 0.1)))
            let line = Self.lines[min(Int(progress * 3.2), Self.lines.count - 1)]
            HStack(spacing: 12) {
                Text(line).frame(width: 126, alignment: .leading)
                Capsule()
                    .fill(Theme.creamDeep)
                    .frame(width: 130, height: 6)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.deepYellow).frame(width: 130 * progress, height: 6)
                    }
            }
        }
    }
}
