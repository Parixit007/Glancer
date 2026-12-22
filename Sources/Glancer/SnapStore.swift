import AppKit
import GlancerCore

/// Saves Snaps to a folder. Getting one into Photos goes through macOS's own share menu,
/// so Glancer never needs permission to touch the photo library.
enum SnapStore {
    static func dateCaption(_ date: Date = Date()) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// Writes the picture and hands back the new file.
    @discardableResult
    static func save(_ image: CGImage, to folder: URL, date: Date = Date()) throws -> URL {
        let data = try image.pngData()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = (SnapRenderer.fileName(for: date) as NSString).deletingPathExtension
        for number in 1...999 {
            let url = folder.appendingPathComponent(number == 1 ? "\(name).png" : "\(name) \(number).png")
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try data.write(to: url, options: .atomic) // a full disk must not leave half a picture behind
            return url
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
