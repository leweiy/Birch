import Foundation

/// Only the local builder publishes this receipt. The helper checks the
/// signature and pinned code hash again after a normal, cancellable quit.
struct BirchUpdate: Codable {
    let version: String
    let build: Int
    let previous: Int
    let commit: String

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Birch Updates")
    }

    static func read(in folder: URL, installed: Int) -> Updater.Release? {
        let app = folder.appendingPathComponent("Pending.app")
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("ready.json")),
              let receipt = try? JSONDecoder().decode(Self.self, from: data),
              receipt.previous == installed, receipt.build > installed,
              receipt.commit.count == 40, receipt.commit.allSatisfy({ $0.isHexDigit }),
              FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent("update.py").path),
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/Birch").path)
        else { return nil }
        return Updater.Release(version: receipt.version, build: receipt.build, archive: app, dmg: app,
                               sha256: nil, notes: "Built locally from Birch \(receipt.commit.prefix(8))",
                               minimumSystemVersion: nil)
    }
}
