import UserNotifications

/// Fills in an alert before iOS shows it. The work happens in `AlertReader`.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?
    private var work: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return contentHandler(request.content) }
        self.content = content
        // The system hands this over once and doesn't touch it again until `finish()`.
        nonisolated(unsafe) let draft = content
        work = Task {
            await AlertReader.fill(draft)
            self.finish()
        }
    }

    override func serviceExtensionTimeWillExpire() {
        work?.cancel()
        finish()
    }

    private func finish() {
        if let content, let handler {
            self.handler = nil
            handler(content)
        }
    }
}
