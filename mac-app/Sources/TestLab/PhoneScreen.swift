import SwiftUI
import ImageIO
import LabKit

/// The phone's screen, about one frame a second. Click to tap, drag to swipe.
struct PhoneScreen: View {
    @Environment(AppModel.self) private var model
    let phone: Phone
    @State private var typing = ""
    @State private var feed = ScreenFeed()
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 10) {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .overlay {
                        GeometryReader { g in
                            Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onEnded { v in
                                let dx = v.translation.width, dy = v.translation.height
                                if abs(dx) < 10, abs(dy) < 10 { feed.tap(v.location.x / g.size.width, v.location.y / g.size.height) }
                                else if abs(dy) > abs(dx) { feed.swipe(dy < 0 ? "up" : "down") }
                                else { feed.swipe(dx < 0 ? "left" : "right") }
                            })
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.4)))
            } else {
                RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.12)).aspectRatio(0.46, contentMode: .fit)
                    .overlay { if feed.problem == nil { ProgressView() } }
            }
            if let p = feed.problem { Text(p).font(.callout).foregroundStyle(.secondary).lineLimit(3) }
            HStack {
                if phone.isAndroid { Button("Back") { feed.press("back") } }
                Button("Home") { feed.press("home") }
                TextField("Type on the phone", text: $typing).onSubmit { feed.type(typing); typing = "" }
                Button("Enter") { feed.press("enter") }
            }.controlSize(.small)
        }
        .onAppear { if let t = model.transport { feed.start(phone, t) } }
        .onChange(of: feed.frames) {
            guard let d = feed.frame else { return }
            Task { if let i = await offMain({ decodeFrame(d) }) { image = NSImage(cgImage: i.image, size: NSSize(width: i.image.width, height: i.image.height)) } }
        }
        .onDisappear { feed.stop() }
    }
}

struct Frame: @unchecked Sendable { let image: CGImage }
/// Unpacks and shrinks a full-size screenshot away from the window's thread.
func decodeFrame(_ d: Data) -> Frame? {
    guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1400,
                                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true]
    return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary).map { Frame(image: $0) }
}
