import Foundation
import Testing
@testable import Intelligence

/// The notetaker's model is `@MainActor`, so it calls the summariser from the main actor.
/// If the work runs there rather than suspending, the window cannot redraw for as long as
/// the model takes, which looks exactly like the app having broken.
@MainActor
struct SummariserBlockingTests {
    @Test(.enabled(if: FoundationModelsSummarizer().isAvailable))
    func summarisingDoesNotBlockTheMainActor() async throws {
        let summarizer = FoundationModelsSummarizer()
        var ticks = 0

        // A heartbeat on the same actor. If summarising suspends properly this keeps
        // running; if it occupies the actor, it cannot run at all.
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                ticks += 1
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        let started = ContinuousClock.now
        _ = try await summarizer.summarise(
            title: "Test",
            thoughts: "",
            transcript: """
                Sara: the warranty pages are the gap. Customers keep calling to ask.
                Trevor: I will compile the vendor PDFs for the top five models by Friday.
                """
        )
        let elapsed = ContinuousClock.now - started
        heartbeat.cancel()

        // Roughly one tick per 50ms if the actor stayed free.
        let expected = Int(elapsed / .milliseconds(50))
        print("SUMMARY took \(elapsed), heartbeat ticked \(ticks) times, expected about \(expected)")
        #expect(ticks > expected / 4,
                "the main actor was blocked for most of \(elapsed): only \(ticks) ticks")
    }
}
