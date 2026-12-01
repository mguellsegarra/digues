import Chatmail
import SwiftUI

extension View {
    /// Delivers core events to `handler` while the view is on screen.
    func coreEvents(_ events: EventDispatcher, _ handler: @escaping @MainActor (CoreEvent) -> Void) -> some View {
        modifier(CoreEventsModifier(events: events, handler: handler))
    }
}

private struct CoreEventsModifier: ViewModifier {
    let events: EventDispatcher
    let handler: @MainActor (CoreEvent) -> Void
    @State private var token: UUID?

    func body(content: Content) -> some View {
        content
            .onAppear { if token == nil { token = events.register(handler) } }
            .onDisappear {
                if let token { events.unregister(token) }
                token = nil
            }
    }
}
