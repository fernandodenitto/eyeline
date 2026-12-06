import Foundation

/// One script file in the library.
public struct LessonItem: Sendable, Equatable, Identifiable, Hashable {
    public var url: URL
    public var title: String
    public var duration: String?
    /// Numeric prefix of the lesson folder or file (`03-copy-into` → 3).
    public var number: Int?
    public var sectionNumber: Int?

    public var id: String { url.path }

    /// `5.3` when both numbers are known, `3` when only one is.
    public var numberLabel: String? {
        switch (sectionNumber, number) {
        case let (section?, lesson?): return "\(section).\(lesson)"
        case let (nil, lesson?): return "\(lesson)"
        default: return nil
        }
    }
}

public struct LibrarySection: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var number: Int?
    public var items: [LessonItem]
}

public enum LibraryScanner {
    static let skippedDirectories: Set<String> = ["node_modules", "build", "dist", "target", "vendor", "Pods"]

    /// Finds scripts under `root`. By default only files named `notes.md` count; with
    /// `includeAllMarkdown` every `.md`/`.markdown`/`.txt` file does.
    public static func scan(root: URL, includeAllMarkdown: Bool = false) -> [LibrarySection] {
        let manager = FileManager.default
        let root = root.standardizedFileURL
        guard let enumerator = manager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var files: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if skippedDirectories.contains(name) { enumerator.skipDescendants() }
                continue
            }
            let lower = name.lowercased()
            if lower == "notes.md" {
                files.append(url)
            } else if includeAllMarkdown, ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) {
                files.append(url)
            }
            if files.count >= 5000 { break }
        }
        return group(files: files.map(\.standardizedFileURL), root: root)
    }

    static func group(files: [URL], root: URL) -> [LibrarySection] {
        var sections: [String: LibrarySection] = [:]
        let rootDepth = root.pathComponents.count

        for url in files {
            let components = Array(url.pathComponents.dropFirst(rootDepth))
            guard !components.isEmpty else { continue }
            let directories = Array(components.dropLast())
            let isNotes = url.lastPathComponent.lowercased() == "notes.md"

            // The lesson is the folder holding `notes.md`, or the file itself otherwise.
            let lessonSlug: String
            var ancestors = directories
            if isNotes, let folder = directories.last {
                lessonSlug = folder
                ancestors.removeLast()
            } else {
                lessonSlug = url.deletingPathExtension().lastPathComponent
            }
            // The section is the nearest numbered ancestor, else the nearest ancestor.
            let sectionDepth = ancestors.lastIndex { numericPrefix($0) != nil } ?? (ancestors.count - 1)
            let sectionSlug = sectionDepth >= 0 ? ancestors[sectionDepth] : ""
            let sectionPath = sectionDepth >= 0 ? ancestors[...sectionDepth].joined(separator: "/") : ""

            let metadata = readMetadata(url)
            let item = LessonItem(
                url: url,
                title: metadata.title?.nilIfEmpty ?? humanize(lessonSlug),
                duration: metadata.duration?.nilIfEmpty,
                number: numericPrefix(lessonSlug),
                sectionNumber: numericPrefix(sectionSlug)
            )
            var section = sections[sectionPath] ?? LibrarySection(
                id: sectionPath,
                title: sectionSlug.isEmpty ? root.lastPathComponent : humanize(sectionSlug),
                number: numericPrefix(sectionSlug),
                items: []
            )
            // Prefer the section name the scripts themselves declare.
            if section.items.isEmpty, let declared = metadata.section?.nilIfEmpty {
                section.title = declared
            }
            section.items.append(item)
            sections[sectionPath] = section
        }

        return sections.values
            .map { section in
                var sorted = section
                sorted.items.sort { a, b in
                    switch (a.number, b.number) {
                    case let (x?, y?) where x != y: return x < y
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: return a.url.path.localizedStandardCompare(b.url.path) == .orderedAscending
                    }
                }
                return sorted
            }
            .sorted { a, b in
                switch (a.number, b.number) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.id.localizedStandardCompare(b.id) == .orderedAscending
                }
            }
    }

    /// `05-data-ingestion` → 5.
    public static func numericPrefix(_ name: String) -> Int? {
        guard let match = name.firstMatch(of: /^[A-Za-z]{0,2}(\d{1,4})(?=$|[-_ .])/) else { return nil }
        return Int(match.1)
    }

    /// `05-data-ingestion` → "Data ingestion".
    public static func humanize(_ slug: String) -> String {
        var text = slug
        if let match = text.firstMatch(of: /^[A-Za-z]{0,2}\d{1,4}[-_ .]+/) {
            text.removeSubrange(match.range)
        }
        text = text.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        text = text.trimmingCharacters(in: .whitespaces)
        guard let first = text.first else { return slug }
        return first.uppercased() + text.dropFirst()
    }

    static func readMetadata(_ url: URL) -> ScriptMetadata {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ScriptMetadata() }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        let head = String(decoding: data, as: UTF8.self)
        return ScriptParser.metadata(of: head)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
