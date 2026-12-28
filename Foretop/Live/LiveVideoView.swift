import SwiftUI
import UIKit

/// Hosts the sample-buffer layer of a `LiveStream`.
struct LiveVideoView: UIViewRepresentable {
    let stream: LiveStream

    func makeUIView(context: Context) -> LayerHost {
        let view = LayerHost()
        view.host(stream.layer)
        return view
    }

    func updateUIView(_ view: LayerHost, context: Context) { view.host(stream.layer) }

    final class LayerHost: UIView {
        private weak var hosted: CALayer?

        func host(_ layer: CALayer) {
            guard hosted !== layer || layer.superlayer !== self.layer else { return }
            hosted?.removeFromSuperlayer()
            self.layer.addSublayer(layer)
            hosted = layer
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // Another view may have taken the layer over since.
            if let hosted, hosted.superlayer === layer { hosted.frame = bounds }
            CATransaction.commit()
        }
    }
}

/// Repeatedly loads `latest.webp`. Used for debug overlays, for cameras go2rtc doesn't serve,
/// and as the low-bandwidth mode.
struct StillsView: View {
    let camera: String
    var query: [String: String?] = [:]
    var interval: Double = 0.4
    var height: Int = 720
    var onFrame: () -> Void = {}

    @Environment(ServerSession.self) private var session
    @State private var image: UIImage?
    @State private var problem: String?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else if let problem {
                VideoMessage(symbol: "video.slash", text: problem)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: "\(camera)\(query)\(interval)") {
            while !Task.isCancelled {
                let started = ContinuousClock.now
                do {
                    var parameters = query
                    parameters["height"] = String(height)
                    // Defeats proxy caches; Frigate ignores it.
                    parameters["cache"] = String(Int(Date.now.timeIntervalSince1970 * 1000))
                    image = try await ImageLoader.shared.image(session.client, "api/\(camera)/latest.webp", query: parameters, maxPixels: CGFloat(height) * 2, cache: false)
                    problem = nil
                    onFrame()
                } catch is CancellationError { return } catch {
                    problem = error.localizedDescription
                    try? await Task.sleep(for: .seconds(3))
                }
                let left = interval - started.duration(to: .now) / .seconds(1)
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            }
        }
    }
}

struct VideoMessage: View {
    let symbol: String
    let text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title2)
            Text(text).font(.footnote).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding()
    }
}
