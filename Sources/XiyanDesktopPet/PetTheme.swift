import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PetThemeChoice: Identifiable {
    static let builtIn = Self(id: "builtin", name: "仅显示按键", author: nil, license: nil)

    let id: String
    let name: String
    let author: String?
    let license: String?
}

struct PetThemeAnchors: Decodable {
    static let defaults = Self(key: CGPoint(x: 318, y: 70), tail: CGPoint(x: 318, y: 102),
                               bell: CGPoint(x: 123, y: 124), status: CGPoint(x: 65, y: 15))

    static let keyOnly = Self(key: CGPoint(x: 200, y: 80), tail: CGPoint(x: 200, y: 104),
                              bell: CGPoint(x: 200, y: 114), status: CGPoint(x: 200, y: 38))

    let key: CGPoint
    let tail: CGPoint
    let bell: CGPoint
    let status: CGPoint

    private enum CodingKeys: String, CodingKey { case key, tail, bell, status }

    private struct Point: Decodable {
        let x: CGFloat
        let y: CGFloat
    }

    private init(key: CGPoint, tail: CGPoint, bell: CGPoint, status: CGPoint) {
        self.key = key
        self.tail = tail
        self.bell = bell
        self.status = status
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func point(_ key: CodingKeys, default fallback: CGPoint) throws -> CGPoint {
            guard let value = try values.decodeIfPresent(Point.self, forKey: key) else { return fallback }
            guard PetTheme.canvas.contains(CGPoint(x: value.x, y: value.y)) else { throw PetThemeError.invalidAnchor(key.rawValue) }
            return CGPoint(x: value.x, y: value.y)
        }
        self.init(key: try point(.key, default: Self.defaults.key),
                  tail: try point(.tail, default: Self.defaults.tail),
                  bell: try point(.bell, default: Self.defaults.bell),
                  status: try point(.status, default: Self.defaults.status))
    }
}

private enum PetThemePose: String, CaseIterable, Decodable {
    case idle, front, side, overShoulder

    init(_ facing: TypingFacing) {
        switch facing {
        case .front: self = .front
        case .side: self = .side
        case .overShoulder: self = .overShoulder
        }
    }
}

private struct PetThemeManifest: Decodable {
    let formatVersion: Int
    let id: String
    let name: String
    let author: String?
    let license: String?
    let poses: [String: String]
    let anchors: PetThemeAnchors?

    var choice: PetThemeChoice {
        PetThemeChoice(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), author: author, license: license)
    }

    static func validID(_ id: String) -> Bool {
        id != PetThemeChoice.builtIn.id && id.range(of: #"\A[a-z0-9][a-z0-9_-]{0,47}\z"#, options: .regularExpression) != nil
    }

    func filename(for pose: PetThemePose) throws -> String {
        guard let filename = poses[pose.rawValue], filename.utf8.count <= 120,
              !filename.hasPrefix("."), !filename.contains("/"), !filename.contains("\\"),
              filename.rangeOfCharacter(from: .controlCharacters) == nil,
              (filename as NSString).pathExtension.lowercased() == "png" else {
            throw PetThemeError.invalidPose(pose.rawValue)
        }
        return filename
    }
}

struct PetTheme {
    static let canvas = CGRect(x: 0, y: 0, width: 400, height: 172)
    let choice: PetThemeChoice
    let anchors: PetThemeAnchors
    private let sprites: [PetThemePose: Sprite]

    private struct Sprite {
        let image: CGImage
        let height: CGFloat
        let centerX: CGFloat

        init(_ image: CGImage) {
            self.image = image
            // Measure the opaque artwork on a small raster, leaving transparent padding and soft shadows out.
            let width = 100
            let rows = 43
            guard let context = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
                height = PetTheme.canvas.height
                centerX = PetTheme.canvas.midX
                return
            }
            let bounds = CGRect(x: 0, y: 0, width: width, height: rows)
            context.clear(bounds)
            context.draw(image, in: bounds)
            var left = width
            var right = 0
            var top = rows
            var bottom = 0
            for y in 0..<rows {
                for x in 0..<width where pixels[y * context.bytesPerRow + x * 4 + 3] > 172 {
                    left = min(left, x)
                    right = max(right, x + 1)
                    top = min(top, y)
                    bottom = max(bottom, y + 1)
                }
            }
            height = bottom > top ? CGFloat(bottom - top) * 4 : PetTheme.canvas.height
            centerX = right > left ? CGFloat(left + right) * 2 : PetTheme.canvas.midX
        }
    }

    fileprivate init(choice: PetThemeChoice, anchors: PetThemeAnchors, images: [PetThemePose: CGImage]) {
        self.choice = choice
        self.anchors = anchors
        sprites = images.mapValues(Sprite.init)
    }

    func draw(in context: CGContext, lift: CGFloat, facing: TypingFacing, turn: PetTurn?, at time: TimeInterval,
              pawBeat: CGFloat, amplitude: CGFloat) {
        let target = PetThemePose(turn?.to ?? facing)
        let start = turn.map { PetThemePose($0.from) } ?? target
        let turnProgress = turn?.progress(at: time, from: 0.10, to: 0.50) ?? 1
        let pose: PetThemePose = lift < 0.5 ? .idle : (turnProgress < 0.5 ? start : target)
        guard let sprite = sprites[pose], let idle = sprites[.idle],
              let leading = sprites[start], let trailing = sprites[target] else { return }
        let activeHeight = leading.height + (trailing.height - leading.height) * turnProgress
        let height = idle.height + (activeHeight - idle.height) * lift
        let scaleY = min(1.50, max(0.65, height / sprite.height))
        let scaleX = 1 - 0.10 * sin(turnProgress * .pi) * lift
        let floorY: CGFloat = 150

        context.saveGState()
        context.translateBy(x: sprite.centerX, y: floorY - 2.4 * pawBeat * amplitude)
        context.scaleBy(x: scaleX, y: scaleY)
        context.translateBy(x: -sprite.centerX, y: Self.canvas.height - floorY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(sprite.image, in: Self.canvas)
        context.restoreGState()
    }
}

final class PetThemeLibrary {
    private let directory: URL
    private let files = FileManager.default

    init(directory: URL = URL.applicationSupportDirectory
        .appendingPathComponent("io.github.harrytted.xiyandesktoppet/Themes", isDirectory: true)) {
        self.directory = directory
    }

    func choices() -> [PetThemeChoice] {
        let folders = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in
            guard let manifest = try? readManifest(at: folder).manifest, manifest.id == folder.lastPathComponent else { return nil }
            return manifest.choice
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func load(_ id: String) throws -> PetTheme {
        guard PetThemeManifest.validID(id) else { throw PetThemeError.invalidID }
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        let contents = try readPackage(at: folder)
        guard contents.theme.choice.id == id else { throw PetThemeError.invalidID }
        return contents.theme
    }

    func install(from folder: URL) throws -> PetTheme {
        let package = try readPackage(at: folder)
        let target = directory.appendingPathComponent(package.theme.choice.id, isDirectory: true)
        let staging = directory.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        for (name, data) in package.files {
            try data.write(to: staging.appendingPathComponent(name))
        }
        if files.fileExists(atPath: target.path) {
            let targetProperties = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard targetProperties.isDirectory == true, targetProperties.isSymbolicLink != true else {
                throw PetThemeError.invalidFile(target.lastPathComponent)
            }
            _ = try files.replaceItemAt(target, withItemAt: staging, backupItemName: nil,
                                        options: [.usingNewMetadataOnly])
        } else {
            try files.moveItem(at: staging, to: target)
        }
        return package.theme
    }

    private func readPackage(at folder: URL) throws -> (theme: PetTheme, files: [String: Data]) {
        let (manifest, manifestData) = try readManifest(at: folder)
        var bytes = ["theme.json": manifestData]
        var images: [PetThemePose: CGImage] = [:]
        for pose in PetThemePose.allCases {
            let filename = try manifest.filename(for: pose)
            let data = try readLocalFile(at: folder.appendingPathComponent(filename), limit: 4 * 1024 * 1024)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(source) as String? == UTType.png.identifier,
                  CGImageSourceGetCount(source) == 1,
                  CGImageSourceGetStatus(source) == .statusComplete,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...1600).contains(width), (1...688).contains(height), width * 172 == height * 400,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { throw PetThemeError.invalidImage(filename) }
            bytes[filename] = data
            images[pose] = image
        }
        return (PetTheme(choice: manifest.choice, anchors: manifest.anchors ?? .defaults, images: images), bytes)
    }

    private func readManifest(at folder: URL) throws -> (manifest: PetThemeManifest, data: Data) {
        let resource = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard resource.isDirectory == true, resource.isSymbolicLink != true else { throw PetThemeError.invalidFile("theme.json") }
        let data = try readLocalFile(at: folder.appendingPathComponent("theme.json"), limit: 32 * 1024)
        let manifest: PetThemeManifest
        do {
            manifest = try JSONDecoder().decode(PetThemeManifest.self, from: data)
        } catch let error as PetThemeError {
            throw error
        } catch {
            throw PetThemeError.invalidManifest
        }
        guard manifest.formatVersion == 1 else { throw PetThemeError.unsupportedVersion(manifest.formatVersion) }
        guard PetThemeManifest.validID(manifest.id) else { throw PetThemeError.invalidID }
        guard (1...48).contains(manifest.choice.name.count),
              manifest.choice.name.rangeOfCharacter(from: .controlCharacters) == nil else { throw PetThemeError.invalidName }
        return (manifest, data)
    }

    private func readLocalFile(at url: URL, limit: Int) throws -> Data {
        let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard properties?.isRegularFile == true, properties?.isSymbolicLink != true,
              let size = properties?.fileSize, (1...limit).contains(size) else {
            throw PetThemeError.invalidFile(url.lastPathComponent)
        }
        return try Data(contentsOf: url)
    }
}

private enum PetThemeError: LocalizedError {
    case invalidManifest, unsupportedVersion(Int), invalidID, invalidName
    case invalidAnchor(String), invalidPose(String), invalidImage(String), invalidFile(String)

    var errorDescription: String? {
        switch self {
        case .invalidManifest: return "无法读取 theme.json。请核对主题格式。"
        case .unsupportedVersion(let version): return "此应用支持主题格式 1，所选主题使用格式 \(version)。"
        case .invalidID: return "主题 id 须使用小写字母、数字、短横线或下划线，并以字母或数字开头。"
        case .invalidName: return "主题名称须包含 1 到 48 个字符。"
        case .invalidAnchor(let key): return "挂点 \(key) 超出了 400 × 172 的画布。"
        case .invalidPose(let pose): return "请为 \(pose) 指定主题文件夹内的 PNG 文件。"
        case .invalidImage(let file): return "\(file) 须为 400 × 172 比例的静态 PNG，最大尺寸为 1600 × 688。"
        case .invalidFile(let file): return "无法导入 \(file)。请检查文件是否存在、大小是否符合主题格式。"
        }
    }
}
