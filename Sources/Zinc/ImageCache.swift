import AppKit
import ImageIO

enum AppIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(forBundleID bundleID: String) -> NSImage {
        let key = bundleID as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let image: NSImage
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: appURL.path)
        } else {
            image = NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

enum ImageThumbnailCache {
    private static let cache = NSCache<NSString, NSImage>()

    /// Returns a cached thumbnail immediately, or `nil` on miss without decoding on the caller thread.
    static func cachedThumbnail(at url: URL, maxPixelSize: CGFloat) -> NSImage? {
        cache.object(forKey: cacheKey(for: url, maxPixelSize: maxPixelSize))
    }

    /// Cache hit is synchronous; misses decode off the main thread.
    static func thumbnail(at url: URL, maxPixelSize: CGFloat) async -> NSImage? {
        let key = cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let image = await Task.detached(priority: .userInitiated) {
            downsample(url: url, maxPixelSize: maxPixelSize)
        }.value

        if let image {
            cache.setObject(image, forKey: key)
        }
        return image
    }

    private static func cacheKey(for url: URL, maxPixelSize: CGFloat) -> NSString {
        let mtime: String
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let modDate = attrs[.modificationDate] as? Date {
            mtime = String(modDate.timeIntervalSince1970)
        } else {
            mtime = "0"
        }
        return "\(url.path)|\(mtime)|\(Int(maxPixelSize))" as NSString
    }

    private static func downsample(url: URL, maxPixelSize: CGFloat) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let size = NSSize(width: cgImage.width, height: cgImage.height)
        return NSImage(cgImage: cgImage, size: size)
    }
}
