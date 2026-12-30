import Foundation

package struct Release: Identifiable {
    package let id: String
    package let date: String
    package let changes: [(title: String, detail: String)]

    package static func parse(_ text: String) throws -> [Release] {
        try text.components(separatedBy: "\n## ").dropFirst().map { section in
            let lines = section.split(separator: "\n")
            let header = lines.first.map { $0.components(separatedBy: " · ") } ?? []
            guard header.count == 2, lines.count > 1 else { throw CocoaError(.fileReadCorruptFile) }
            let changes = try lines.dropFirst().map { line -> (String, String) in
                let parts = line.components(separatedBy: "**")
                guard parts.count == 3, parts[0] == "- ", !parts[1].isEmpty, parts[2].hasPrefix(" ") else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return (parts[1], String(parts[2].dropFirst()))
            }
            return Release(id: header[0], date: header[1], changes: changes)
        }
    }

    package func markSeen(in store: UserDefaults) {
        var seen = store.stringArray(forKey: "seenReleases") ?? []
        if !seen.contains(id) {
            seen.append(id)
            store.set(seen, forKey: "seenReleases")
        }
    }

    package func isNew(in store: UserDefaults) -> Bool {
        store.stringArray(forKey: "seenReleases")?.contains(id) != true
    }
}
