import CoreImage
import Foundation

/// Saves posture examples and their photos in Application Support, readable only by this user.
final class PostureStore: ObservableObject {
    static let maximumUnanswered = 12

    @Published private(set) var examples: [PostureExample] = []
    private let folder: URL
    private var index: URL { folder.appendingPathComponent("postures.json") }

    var unanswered: [PostureExample] { examples.filter { $0.verdict == nil } }

    init(folder: URL = .applicationSupportDirectory.appendingPathComponent("FaceMonitor/Postures")) {
        self.folder = folder
        if let data = try? Data(contentsOf: index) {
            examples = (try? JSONDecoder().decode([PostureExample].self, from: data)) ?? []
        }
    }

    func photo(of example: PostureExample) -> URL { folder.appendingPathComponent("\(example.id).jpg") }

    func add(_ example: PostureExample, photo data: Data) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try data.write(to: photo(of: example), options: .atomic)
        examples.insert(example, at: 0)
        save()
    }

    func setVerdict(_ verdict: Verdict?, for id: PostureExample.ID) {
        guard let position = examples.firstIndex(where: { $0.id == id }) else { return }
        examples[position].verdict = verdict
        save()
    }

    func remove(_ example: PostureExample) {
        try? FileManager.default.removeItem(at: photo(of: example))
        examples.removeAll { $0.id == example.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(examples) { try? data.write(to: index, options: .atomic) }
    }

    /// A small mirrored photo, matching what the user sees in Live View.
    static func jpeg(from buffer: CVPixelBuffer) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer).oriented(.upMirrored)
        let scale = min(1, 480 / image.extent.width)
        return CIContext().jpegRepresentation(
            of: image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        )
    }
}
