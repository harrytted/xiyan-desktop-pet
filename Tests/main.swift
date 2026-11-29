import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CheckError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw CheckError(message: message) }
}

func expectRejection(_ message: String, _ operation: () throws -> Void) throws {
    do { try operation() } catch { return }
    throw CheckError(message: message)
}

let files = FileManager.default
let work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let source = work.appendingPathComponent("Fixture", isDirectory: true)
let library = PetThemeLibrary(directory: work.appendingPathComponent("Installed"))

func createFixture() throws {
    try files.createDirectory(at: source, withIntermediateDirectories: true)
    let names = ["idle": "idle.png", "front": "front.png", "side": "side.png", "overShoulder": "over-shoulder.png"]
    let attributes: [String: Any] = [
        "formatVersion": 1, "id": "test-theme", "name": "测试主题", "poses": names,
        "anchors": ["key": ["x": 312, "y": 65]]
    ]
    try JSONSerialization.data(withJSONObject: attributes).write(to: source.appendingPathComponent("theme.json"))
    guard let context = CGContext(data: nil, width: 400, height: 172, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CheckError(message: "Unable to create the test image")
    }
    context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 80, y: 25, width: 120, height: 90))
    guard let image = context.makeImage() else { throw CheckError(message: "Unable to render the test image") }
    for name in names.values {
        let url = source.appendingPathComponent(name)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CheckError(message: "Unable to encode the test image")
        }
        CGImageDestinationAddImage(destination, image, nil)
        try check(CGImageDestinationFinalize(destination), "Unable to write the test image")
    }
}

func example(_ name: String) throws -> URL {
    let target = work.appendingPathComponent(name, isDirectory: true)
    try files.copyItem(at: source, to: target)
    return target
}

func editManifest(in folder: URL, _ change: (inout [String: Any]) throws -> Void) throws {
    let file = folder.appendingPathComponent("theme.json")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
    guard var manifest = json as? [String: Any] else { throw CheckError(message: "Invalid fixture manifest") }
    try change(&manifest)
    try JSONSerialization.data(withJSONObject: manifest).write(to: file)
}

func checkInstallation() throws {
    let first = try example("First")
    let imported = try library.install(from: first)
    try check(imported.choice.name == "测试主题" && imported.anchors.key.x == 312, "Example metadata did not load.")
    try files.removeItem(at: first)
    try check(library.load("test-theme").choice.name == "测试主题", "Installed theme depends on the source folder.")

    let update = try example("Update")
    try editManifest(in: update) { $0["name"] = "新测试主题" }
    _ = try library.install(from: update)
    try check(library.choices().map(\.name) == ["新测试主题"], "Import did not replace the matching theme ID.")

    let another = try example("Another")
    try editManifest(in: another) { $0["id"] = "another-theme" }
    _ = try library.install(from: another)
    try check(Set(library.choices().map(\.id)) == ["test-theme", "another-theme"], "Multiple themes did not coexist.")
}

func checkValidation() throws {
    let traversal = try example("Traversal")
    try editManifest(in: traversal) { manifest in
        guard var poses = manifest["poses"] as? [String: String] else {
            throw CheckError(message: "Invalid pose fixture")
        }
        poses["idle"] = "../outside.png"
        manifest["poses"] = poses
    }
    try expectRejection("Accepted a PNG path outside the theme folder.") { _ = try library.install(from: traversal) }

    let symlink = try example("Symlink")
    let link = symlink.appendingPathComponent("idle.png")
    try files.removeItem(at: link)
    try files.createSymbolicLink(at: link, withDestinationURL: source.appendingPathComponent("idle.png"))
    try expectRejection("Accepted a symbolic link as a pose.") { _ = try library.install(from: symlink) }

    let future = try example("Future")
    try editManifest(in: future) { $0["formatVersion"] = 2 }
    try expectRejection("Accepted an unsupported format version.") { _ = try library.install(from: future) }

    let anchor = try example("Anchor")
    try editManifest(in: anchor) { $0["anchors"] = ["key": ["x": 501, "y": 65]] }
    try expectRejection("Accepted an off-canvas anchor.") { _ = try library.install(from: anchor) }

    let broken = try example("Broken")
    try Data("not a PNG".utf8).write(to: broken.appendingPathComponent("front.png"))
    try expectRejection("Accepted an undecodable image.") { _ = try library.install(from: broken) }
    try check(library.load("test-theme").choice.name == "新测试主题", "Rejected imports replaced the working theme.")
}

func checkPersistence() throws {
    let suite = "PetThemeChecks.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { throw CheckError(message: "Cannot create test preferences") }
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PetModel(defaults: defaults, themeLibrary: library)
    try check(model.motionSettings.preset == .natural, "Existing users should start on the natural preset.")
    try model.selectTheme("test-theme")
    model.motionSettings = MotionPreset.quiet.settings
    model.motionSettings.turnInterval = 1.35

    let reopened = PetModel(defaults: defaults, themeLibrary: library)
    try check(reopened.themeID == "test-theme", "The theme selection was lost on relaunch.")
    try check(reopened.motionSettings.turnInterval == 1.35 && !reopened.motionSettings.showsBell &&
              reopened.motionSettings.preset == nil, "The customized motion settings were lost on relaunch.")
    try reopened.selectTheme(PetThemeChoice.builtIn.id)
    try check(PetModel(defaults: defaults, themeLibrary: library).themeID == PetThemeChoice.builtIn.id,
              "The built-in theme choice was lost on relaunch.")
}

do {
    try createFixture()
    try checkInstallation()
    print("PASS: copied, replaced and switched between themes")
    try checkValidation()
    print("PASS: rejected unsafe and incomplete packages without replacing the installed theme")
    try checkPersistence()
    print("PASS: restored theme selection, motion preset and custom settings")
} catch {
    fputs("FAIL: \(error.localizedDescription)\n", stderr)
    exit(1)
}
