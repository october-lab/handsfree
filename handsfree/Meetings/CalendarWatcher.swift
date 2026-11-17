import EventKit
import Foundation
import Observation
import UserNotifications

/// Optional calendar help, all local: names a new meeting after the event happening now, and
/// a minute before a call with a video link asks "starting — start notes?".
@Observable
final class CalendarWatcher: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CalendarWatcher()

    private(set) var isConnected = false

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var notified: Set<String> = []

    private static let category = "MEETING_START"
    private nonisolated static let startAction = "START_NOTES"
    private static let checkEvery: TimeInterval = 30
    private static let leadTime: TimeInterval = 60
    private static let videoHosts = [
        "zoom.us/", "meet.google.com/", "teams.microsoft.com/", "teams.live.com/", "webex.com/",
        "whereby.com/", "facetime.apple.com/", "around.co/", "slack.com/huddle",
    ]

    /// At launch: pick up an earlier "Connect calendar" without asking again.
    func startIfConnected() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let start = UNNotificationAction(identifier: Self.startAction, title: "Start notes", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [start], intentIdentifiers: []),
        ])
        isConnected = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if isConnected {
            startWatching()
        }
    }

    /// "Connect calendar": asks for calendar and notification access the first time.
    func connect() async {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        isConnected = granted
        guard granted else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        startWatching()
    }

    /// The event happening now (or starting within 5 minutes), for naming a new meeting.
    func currentEventTitle() -> String? {
        guard isConnected else { return nil }
        let now = Date()
        let events = store.events(matching: store.predicateForEvents(
            withStart: now.addingTimeInterval(-3 * 3600), end: now.addingTimeInterval(300), calendars: nil
        ))
        return events
            .filter { !$0.isAllDay && $0.endDate > now && $0.startDate <= now.addingTimeInterval(300) }
            .sorted { abs($0.startDate.timeIntervalSince(now)) < abs($1.startDate.timeIntervalSince(now)) }
            .first?.title
    }

    // MARK: Prompts

    private func startWatching() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkEvery, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkUpcoming() }
        }
        checkUpcoming()
    }

    private func checkUpcoming() {
        guard isConnected, !MeetingRecorder.shared.isActive else { return }
        let now = Date()
        let soon = store.events(matching: store.predicateForEvents(
            withStart: now, end: now.addingTimeInterval(Self.leadTime + Self.checkEvery), calendars: nil
        ))
        for event in soon where !event.isAllDay && hasVideoLink(event) {
            let key = (event.eventIdentifier ?? event.title) + "\(event.startDate.timeIntervalSince1970)"
            guard notified.insert(key).inserted else { continue }
            notify(title: event.title ?? "Meeting")
        }
    }

    private func hasVideoLink(_ event: EKEvent) -> Bool {
        let text = [event.url?.absoluteString, event.location, event.notes]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        return Self.videoHosts.contains { text.contains($0) }
    }

    private func notify(title: String) {
        let content = UNMutableNotificationContent()
        content.title = "\(title) starting — start notes?"
        content.body = "Notes stay on this Mac. Let people know you're taking notes."
        content.categoryIdentifier = Self.category
        content.userInfo = ["title": title]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == Self.startAction
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let title = response.notification.request.content.userInfo["title"] as? String
        await MainActor.run {
            MeetingRecorder.shared.begin(title: title, fromCalendar: true)
        }
    }
}
