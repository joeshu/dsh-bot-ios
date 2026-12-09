import Foundation

/// A reader belongs to the conversation and draft context, not to a transient
/// streaming row. Its frozen text survives step promotion and turn completion.
struct ChatTextPresentation: Identifiable {
    enum Kind { case generatedText, quote, thinking }

    let id = UUID()
    let sessionID: String
    let composerGeneration: UUID
    let kind: Kind
    let text: String
    var isComplete = true

    func belongs(to sessionID: String, generation: UUID) -> Bool {
        self.sessionID == sessionID && composerGeneration == generation
    }

    func appendingQuote(to draft: String) -> String {
        let quote = text.components(separatedBy: .newlines)
            .map { "> " + $0 }.joined(separator: "\n")
        return draft.isEmpty ? quote + "\n" : draft + "\n\n" + quote + "\n"
    }
}
