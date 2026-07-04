import Foundation
import OSLog
import SwiftData

/// Creates a SwiftData `ModelContainer`, falling back to an in-memory container
/// if the primary store cannot be opened.
enum ContainerFactory {

    /// The outcome of a container creation attempt.
    struct ContainerOutcome {
        /// A usable container — either the requested one or an in-memory fallback.
        let container: ModelContainer
        /// Non-nil when the primary container failed and the fallback was used.
        let error: (any Error)?
    }

    private static let logger = Logger(subsystem: "rtob.dev.Transit", category: "ContainerFactory")

    /// Attempts to create a `ModelContainer` with the given configuration.
    /// If that fails, creates an in-memory fallback so the app can still launch.
    ///
    /// `makePrimary` is injectable so tests can exercise the fallback path
    /// deterministically: SwiftData opens its store lazily, so a bogus store URL
    /// no longer fails at init, making filesystem-based failure injection
    /// unreliable. Production uses the default, which creates the real container.
    static func makeContainer(
        schema: Schema,
        configuration: ModelConfiguration,
        makePrimary: (Schema, ModelConfiguration) throws -> ModelContainer = {
            try ModelContainer(for: $0, configurations: [$1])
        }
    ) -> ContainerOutcome {
        do {
            let container = try makePrimary(schema, configuration)
            return ContainerOutcome(container: container, error: nil)
        } catch {
            logger.error("ModelContainer init failed: \(error.localizedDescription). Falling back to in-memory store.")
            // Fallback: in-memory container so the app remains usable.
            let fallbackConfig = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
            // If even the fallback fails, there's nothing we can do — this is a fatal environment issue.
            // swiftlint:disable:next force_try
            let fallback = try! ModelContainer(for: schema, configurations: [fallbackConfig])
            return ContainerOutcome(container: fallback, error: error)
        }
    }
}
