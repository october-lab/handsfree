import CleanupKit
import Foundation
import FoundationModels

@Generable
struct GeneratedSummary {
    @Guide(description: "A short meeting title, 3 to 6 words")
    var title: String
    @Guide(description: "The main points, as short bullets. At most 5.", .maximumCount(5))
    var summary: [String]
    @Guide(description: "Decisions that were made. Empty if none.")
    var decisions: [String]
    @Guide(description: "Tasks someone agreed to do. Empty if none.")
    var actionItems: [GeneratedAction]
}

@Generable
struct GeneratedAction {
    @Guide(description: "The task, starting with a verb")
    var text: String
    @Guide(description: "Who will do it, only if the transcript says so. Otherwise an empty string.")
    var owner: String
}

/// Makes the summary on this Mac with Apple's on-device model. The context is about 4K tokens,
/// so long meetings are summarised in ~5-minute chunks first, then combined.
enum MeetingSummarizer {
    private static let chunkInstructions = """
        You summarise one part of a meeting transcript. "Me" is the user; "Others" are the other \
        people on the call. Write 3 to 6 short bullet points of what was said, decided or agreed. \
        Keep names, numbers and dates exactly. Never add anything that isn't in the transcript.
        """

    private static let finalInstructions = """
        You write meeting notes from a meeting's transcript or part summaries. "Me" is the user. \
        The user's own notes list the topics they care most about: cover those first and keep \
        their wording. Keep names, numbers and dates exactly. Never add anything that wasn't said. \
        An action item's owner is "Me" when the user agreed to it.
        """

    private static let maxNotesWords = 250
    private static let maxFinalInputWords = 1500

    static func summarize(_ meeting: Meeting) async {
        guard SystemLanguageModel.default.availability == .available else {
            meeting.summaryState = .unavailable
            return
        }
        let lines = meeting.lines.map {
            MeetingText.Line(speaker: $0.speaker.rawValue, start: $0.start, text: $0.text)
        }
        guard !lines.isEmpty || !meeting.notes.isEmpty else {
            meeting.summaryState = .failed
            return
        }

        do {
            let material = try await material(from: lines)
            let result = try await combine(material: material, notes: meeting.notes)
            apply(result, to: meeting)
            meeting.summaryState = .done
        } catch {
            meeting.summaryState = .failed
        }
    }

    /// One chunk: the transcript itself. More: a short summary of each chunk.
    private static func material(from lines: [MeetingText.Line]) async throws -> String {
        let chunks = MeetingText.chunks(lines)
        if chunks.count <= 1 {
            return chunks.first ?? ""
        }
        var parts: [String] = []
        for (index, chunk) in chunks.enumerated() {
            let session = LanguageModelSession(instructions: chunkInstructions)
            let response = try await session.respond(
                to: "Part \(index + 1) of the transcript:\n\(chunk)",
                options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 300)
            )
            parts.append("Part \(index + 1):\n\(response.content)")
        }
        return MeetingText.clip(parts.joined(separator: "\n\n"), maxWords: maxFinalInputWords)
    }

    private static func combine(material: String, notes: String) async throws -> GeneratedSummary {
        var prompt = ""
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty {
            prompt += "The user's notes (priority topics):\n\(MeetingText.clip(trimmedNotes, maxWords: maxNotesWords))\n\n"
        }
        prompt += "Meeting:\n\(material)"
        let session = LanguageModelSession(instructions: finalInstructions)
        let response = try await session.respond(
            to: prompt,
            generating: GeneratedSummary.self,
            options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 700)
        )
        return response.content
    }

    private static func apply(_ result: GeneratedSummary, to meeting: Meeting) {
        meeting.summary = Array(result.summary.prefix(5))
        meeting.decisions = result.decisions
        meeting.actionItems = result.actionItems.map { action in
            let owner = action.owner.trimmingCharacters(in: .whitespaces)
            return ActionItem(text: action.text, owner: owner.isEmpty ? nil : owner)
        }
        // Keep a title the user or the calendar gave; replace only the automatic one.
        let title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !meeting.fromCalendar, meeting.title.hasPrefix("Meeting, "), !title.isEmpty {
            meeting.title = title
        }
    }
}

/// Answers a question about one meeting from its summary and the best-matching transcript parts.
enum MeetingAsk {
    static let notMentioned = "Not mentioned in this meeting."

    private static let instructions = """
        You answer questions about one meeting, using only the meeting material given. "Me" is the \
        user. Answer in one to three short sentences. If the material doesn't contain the answer, \
        reply exactly: \(notMentioned)
        """

    private static let maxChunkWords = 700

    static func answer(_ question: String, summary: [String], decisions: [String], lines: [TranscriptLine]) async -> String {
        guard SystemLanguageModel.default.availability == .available else {
            return "Apple Intelligence is off, so questions can't be answered. Turn it on in System Settings."
        }
        let chunks = MeetingText.chunks(lines.map {
            MeetingText.Line(speaker: $0.speaker.rawValue, start: $0.start, text: $0.text)
        })
        let best = MeetingText.bestChunks(chunks, for: question).map { MeetingText.clip($0, maxWords: maxChunkWords) }
        guard !best.isEmpty || !summary.isEmpty else { return notMentioned }

        var material = ""
        if !summary.isEmpty {
            material += "Summary:\n" + summary.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !decisions.isEmpty {
            material += "Decisions:\n" + decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !best.isEmpty {
            material += "Transcript excerpts:\n" + best.joined(separator: "\n…\n")
        }

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(
                to: "\(material)\n\nQuestion: \(question)",
                options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 200)
            )
            let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? notMentioned : text
        } catch {
            return "Couldn't answer that just now. Try a shorter question."
        }
    }
}
