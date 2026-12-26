import ImageIO
import UniformTypeIdentifiers
import UserNotifications

/// Decrypts a Frigate alert on the device and attaches its thumbnail.
nonisolated enum AlertReader {
    static func fill(_ content: UNMutableNotificationContent) async {
        guard let encoded = content.userInfo["body"] as? String, let body = Data(base64Encoded: encoded),
              let serverID = (content.userInfo["server"] as? String).flatMap(UUID.init(uuidString:)),
              let profile = ProfileStore.load().first(where: { $0.id == serverID }) else { return }
        let secrets = ProfileStore.secrets(for: serverID)
        guard let keys = secrets.push,
              let clear = try? WebPushDecryptor.decrypt(body, keys: keys),
              let message = try? JSONDecoder().decode(PushMessage.self, from: clear) else { return }

        content.title = message.title
        content.body = message.message
        content.userInfo = ["server": serverID.uuidString, "url": message.direct_url ?? "/", "id": message.id ?? ""]
        if ProfileStore.load().count > 1 { content.subtitle = profile.name }
        if let id = message.id, !id.isEmpty { content.threadIdentifier = id }
        if let image = message.image, !image.isEmpty, let attachment = await attachment(image, profile: profile, secrets: secrets) {
            content.attachments = [attachment]
        }
    }

    private static func attachment(_ path: String, profile: ServerProfile, secrets: ServerSecrets) async -> UNNotificationAttachment? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: configuration, delegate: ServerTrustDelegate(profile: profile, secrets: secrets), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        for base in [profile.localURL, profile.url].compactMap({ $0 }) {
            if !profile.username.isEmpty {
                var login = URLRequest(url: base.appendingServerPath("api/login"))
                login.httpMethod = "POST"
                login.apply(secrets.activeHeaders)
                login.setValue("application/json", forHTTPHeaderField: "Content-Type")
                login.httpBody = try? JSONEncoder().encode(["user": profile.username, "password": secrets.password])
                guard let (_, response) = try? await session.data(for: login),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            }
            var request = URLRequest(url: base.appendingServerPath(path))
            request.apply(secrets.activeHeaders)
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.mimeType?.hasPrefix("image/") == true else { continue }
            // Frigate serves WebP, which notification attachments don't support.
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(output, image, nil)
            guard CGImageDestinationFinalize(output) else { return nil }
            return try? UNNotificationAttachment(identifier: "thumbnail", url: file)
        }
        return nil
    }
}
