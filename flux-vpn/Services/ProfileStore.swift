import Foundation

nonisolated enum ProfileStore {
    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("FluxVPN", isDirectory: true)
    }

    static var profileURL: URL {
        directoryURL.appendingPathComponent("profile.json")
    }

    static func load() -> VPNProfile {
        if let data = try? Data(contentsOf: profileURL),
           let profile = try? JSONDecoder().decode(VPNProfile.self, from: data) {
            return profile
        }
        // Support optional pre-bundled default-profile.json for zero-setup custom distributions
        if let bundledURL = Bundle.main.url(forResource: "default-profile", withExtension: "json"),
           let data = try? Data(contentsOf: bundledURL),
           let profile = try? JSONDecoder().decode(VPNProfile.self, from: data) {
            try? save(profile)
            return profile
        }
        return .empty
    }

    static func save(_ profile: VPNProfile) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profile)
        try data.write(to: profileURL, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profileURL.path)
    }

    static func parseJSON(_ raw: String) throws -> VPNProfile {
        guard let data = raw.data(using: .utf8) else {
            throw NSError(domain: "FluxVPN", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8 text"])
        }
        return try JSONDecoder().decode(VPNProfile.self, from: data)
    }

    static func exportJSON(_ profile: VPNProfile) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profile)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
