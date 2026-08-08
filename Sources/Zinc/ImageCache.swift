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

    static func thumbnail(at url: URL, maxPixelSize: CGFloat) -> NSImage? {
        let key = cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = downsample(url: url, maxPixelSize: maxPixelSize) else { return nil }
        cache.setObject(image, forKey: key)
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
        let image = NSImage(cgImage: cgImage, size: size)
        return image
    }
}
