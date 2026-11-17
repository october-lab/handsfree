import SwiftUI

/// A slim "Ask about this meeting…" field, answered on this Mac, only from the meeting.
struct AskField: View {
    enum Context {
        /// The meeting being recorded: transcript so far, no summary yet.
        case live
        case saved(Meeting)
    }

    let context: Context

    @State private var question = ""
    @State private var answer: String?
    @State private var asked = ""
    @State private var thinking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let answer {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(asked).fontWeight(.semibold)
                        Spacer()
                        Button {
                            self.answer = nil
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close answer")
                    }
                    Text(answer)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.selection.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                TextField("Ask about this meeting…", text: $question)
                    .textFieldStyle(.plain)
                    .onSubmit(ask)
                if thinking {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "return")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.separator))
        }
    }

    private func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !thinking else { return }
        thinking = true
        asked = text
        question = ""
        Task {
            let result: String
            switch context {
            case .live:
                result = await MeetingAsk.answer(text, summary: [], decisions: [], lines: MeetingRecorder.shared.lines)
            case .saved(let meeting):
                result = await MeetingAsk.answer(
                    text, summary: meeting.summary, decisions: meeting.decisions, lines: meeting.lines
                )
            }
            answer = result
            thinking = false
        }
    }
}
