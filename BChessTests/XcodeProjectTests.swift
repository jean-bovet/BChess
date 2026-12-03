//
//  XcodeProjectTests.swift
//  BChessTests
//
//  Nothing regenerates `BChess.xcodeproj/project.xcproj` any more, and its synchronized folders read the disk.
//  These tests hold its shape: what a folder may contain, who owns what, no signing team, the languages.
//

import Foundation
import Testing

nonisolated struct XcodeProjectTests {

    // MARK: The project and the disk

    private typealias Node = [String: Any]

    private func project() throws -> Node {
        let url = repoRoot.appendingPathComponent("BChess.xcodeproj/project.xcproj")
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? Node)
    }

    /// Every node of the `files` tree with its path from the repo root.
    private func fileNodes(_ project: Node) throws -> [(path: String, node: Node)] {
        func walk(_ nodes: [Node], prefix: String) -> [(path: String, node: Node)] {
            nodes.flatMap { node -> [(path: String, node: Node)] in
                let own = (node["path"] as? String).map { prefix.isEmpty ? $0 : prefix + "/" + $0 } ?? prefix
                let children = (node["children"] as? [Node]).map { walk($0, prefix: own) } ?? []
                return [(own, node)] + children
            }
        }
        return walk(try #require(project["files"] as? [Node]), prefix: "")
    }

    private func folders(_ project: Node) throws -> [(path: String, node: Node)] {
        try fileNodes(project).filter { $0.node["kind"] as? String == "folder" }
    }

    /// Files under `directory`, relative to the repo root, hidden files and ignored subfolders included;
    /// `.DS_Store` aside. A symbolic link counts as a file: Xcode follows it. Not recursive: every entry of
    /// the directory itself (a bundle such as an asset catalog is an entry, a subfolder too).
    private func filesOnDisk(under directory: String, recursive: Bool = true) throws -> [String] {
        let base = repoRoot.appendingPathComponent(directory)
        let manager = FileManager.default
        var found: [String] = []
        if recursive {
            let walker = try #require(manager.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
            for case let url as URL in walker {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory != true || values.isSymbolicLink == true else { continue }
                found.append(directory + "/" + url.path.dropFirst(base.path.count + 1))
            }
        } else {
            found = try manager.contentsOfDirectory(atPath: base.path).map { directory + "/" + $0 }
        }
        return found.filter { ($0 as NSString).lastPathComponent != ".DS_Store" }.sorted()
    }

    /// Every path in the git index, read once.
    private func trackedFiles() throws -> Set<String> {
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-C", repoRoot.path, "ls-files", "-z"]
        let output = Pipe()
        git.standardOutput = output
        try git.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        git.waitUntilExit()
        try #require(git.terminationStatus == 0, "git ls-files failed in \(repoRoot.path)")
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\0").map(String.init))
    }

    // MARK: Folders

    private static let sourceExtensions: Set<String> = ["swift", "c", "cc", "cpp", "m", "mm", "h", "hpp"]

    /// A synchronized folder reads the disk, not git: an ignored, hidden or Finder-copied file would compile
    /// here and be absent on Xcode Cloud.
    @Test func everyFileInAFolderIsTracked() throws {
        let tracked = try trackedFiles()
        for (path, _) in try folders(try project()) {
            try #require(tracked.contains { $0.hasPrefix(path + "/") }, "git tracks nothing under \(path)")
            for file in try filesOnDisk(under: path) {
                let isTracked = tracked.contains(file)
                #expect(isTracked, "\(file) is in the synchronized folder \(path) but not tracked by git")
            }
        }
    }

    /// A folder file is compiled or shipped: only sources and headers, and the few named files.
    @Test func foldersHoldOnlySourcesAndNamedFiles() throws {
        let named: Set<String> = [
            "iOS/Info.plist", "macOS/Info.plist", "macOS/macOS.entitlements", "BChessTests/Info.plist", "BChess/Openings.pgn",
        ]
        for (path, _) in try folders(try project()) {
            for file in try filesOnDisk(under: path) {
                let allowed = Self.sourceExtensions.contains((file as NSString).pathExtension) || named.contains(file)
                #expect(allowed, "\(file) is neither a source, a header nor a named file; keep it out of the folder \(path)")
            }
        }
    }

    // MARK: Explicit files

    /// The files directly in `Shared/` are project files of their own, not part of a folder.
    @Test func sharedRootFilesAreInTheProject() throws {
        let project = try project()
        let explicit = Set(try fileNodes(project).filter { $0.node["kind"] == nil && $0.path.hasPrefix("Shared/") }.map(\.path))
        let subfolders = Set(try folders(project).map(\.path))
        let onDisk = Set(try filesOnDisk(under: "Shared", recursive: false)).subtracting(subfolders)
        #expect(onDisk.subtracting(explicit).isEmpty, "not in the project: \(onDisk.subtracting(explicit).sorted())")
        #expect(explicit.subtracting(onDisk).isEmpty, "in the project, not on disk: \(explicit.subtracting(onDisk).sorted())")
    }

    // MARK: Signing

    /// The team and a machine's own paths never enter the project (public repo): Xcode's Signing pane writes
    /// the team there, and a file picker writes an absolute path.
    @Test func noSigningTeamOrAbsolutePath() throws {
        func scan(_ value: Any, at path: String) {
            if let dictionary = value as? Node {
                for (key, child) in dictionary {
                    #expect(!key.hasPrefix("DEVELOPMENT_TEAM"), "\(path)/\(key) sets a signing team")
                    if key == "legacy-team-id" {
                        #expect((child as? String)?.isEmpty ?? true, "\(path)/\(key) is not empty")
                    }
                    scan(child, at: path + "/" + key)
                }
            } else if let array = value as? [Any] {
                for (index, child) in array.enumerated() { scan(child, at: path + "[\(index)]") }
            } else if let string = value as? String {
                #expect(!string.hasPrefix("/") && !string.contains("/Users/"), "\(path) holds the absolute path \(string)")
            }
        }
        scan(try project(), at: "project")
    }

    // MARK: Membership

    /// What owns what, as `project.xcproj` writes it: an explicit file lists `Target/phase`, a folder lists
    /// plain targets and its exceptions. A wanted change edits these tables in the same commit.
    private static let explicitFiles: [String: [String]] = [
        "Shared/Assets.xcassets": ["BChess (iOS)/resources", "BChess (macOS)/resources"],
        "Shared/BChessUIApp.swift": ["BChess (iOS)/compile-sources", "BChess (macOS)/compile-sources"],
        "Shared/ChessDocument.swift": ["BChess (iOS)/compile-sources", "BChess (macOS)/compile-sources"],
        "Shared/FullMove.swift": ["BChess (iOS)/compile-sources", "BChess (macOS)/compile-sources", "BChessTests/compile-sources"],
        "Shared/Game.swift": ["BChess (iOS)/compile-sources", "BChess (macOS)/compile-sources", "BChessTests/compile-sources"],
        "Shared/Localizable.xcstrings": ["BChess (iOS)/resources", "BChess (macOS)/resources"],
        "Shared/PiecesFactory.swift": ["BChess (iOS)/compile-sources", "BChess (macOS)/compile-sources", "BChessTests/compile-sources"],
        "Shared/PrivacyInfo.xcprivacy": ["BChess (iOS)/resources", "BChess (macOS)/resources"],
        "Shared/SettingsView.swift": ["BChess (iOS)/compile-sources", "BChess (macOS)/compile-sources"],
        "Shared/ThirdPartyNotices.txt": ["BChess (iOS)/resources", "BChess (macOS)/resources", "BChessTests/resources"],
        "Signing.xcconfig": [],
    ]

    private static let appsAndTests = ["BChess (iOS)", "BChess (macOS)", "BChessTests"]
    private static let appsAndTool = ["BChess (iOS)", "BChess (macOS)", "BChessUCI"]

    /// path: (target-membership, membership-exceptions as "Target includes/excludes file").
    private static let folderTable: [String: (owners: [String], exceptions: [String])] = [
        "BChess": (["BChessUCI"], [
            "BChess (iOS) includes Openings.pgn", "BChess (iOS) includes UCI/FENgineInfo+Extension.swift",
            "BChess (macOS) includes Openings.pgn", "BChess (macOS) includes UCI/FENgineInfo+Extension.swift",
            "BChessTests includes Openings.pgn", "BChessTests includes UCI/FENgineInfo+Extension.swift",
            "BChessTests includes UCI/UCI.swift",
        ]),
        "BChessGalleryTests": (["BChessGalleryTests"], [
            "BChessMacGalleryTests includes GalleryBoundaries.swift", "BChessMacGalleryTests includes GalleryFixtures.swift",
        ]),
        "BChessMacGalleryTests": (["BChessMacGalleryTests"], []),
        "BChessTests": (["BChessTests"], ["BChessTests excludes Info.plist"]),
        "BChessUITests": (["BChessUITests"], []),
        "iOS": (["BChess (iOS)"], ["BChess (iOS) excludes Info.plist"]),
        "macOS": (["BChess (macOS)"], ["BChess (macOS) excludes Info.plist"]),
        "Shared/Bridge": (appsAndTool + ["BChessTests"], []),
        "Shared/Engine": (appsAndTool + ["BChessTests"], []),
        "Shared/Model": (appsAndTests, []),
        "Shared/Views": (["BChess (iOS)", "BChess (macOS)"], []),
    ]

    /// An explicit resource that loses a target still builds and passes every other test: only this table sees it.
    @Test func membershipMatchesTheTable() throws {
        let project = try project()
        let targets = try #require(project["targets"] as? [Node])
        var phases: [String: Set<String>] = [:]
        for target in targets {
            let name = try #require(target["name"] as? String)
            phases[name] = Set(target["build-phases"] as? [String] ?? [])
        }
        let nodes = try fileNodes(project)

        let explicit = nodes.filter { $0.node["kind"] == nil && $0.path.hasPrefix("Shared/") || $0.path == "Signing.xcconfig" }
        #expect(Set(explicit.map(\.path)) == Set(Self.explicitFiles.keys), "explicit files differ from the table")
        for (path, node) in explicit {
            let owners = (node["target-membership"] as? [String] ?? []).sorted()
            #expect(owners == (Self.explicitFiles[path] ?? []).sorted(), "\(path) is owned by \(owners)")
            for owner in owners {
                let parts = owner.split(separator: "/", maxSplits: 1).map(String.init)
                #expect(parts.count == 2 && phases[parts[0]]?.contains(parts[1]) == true,
                        "\(path): \(owner) names no target with that phase")
            }
        }

        let folderNodes = try folders(project)
        #expect(Set(folderNodes.map(\.path)) == Set(Self.folderTable.keys), "folders differ from the table")
        for (path, node) in folderNodes {
            guard let expected = Self.folderTable[path] else { continue }
            let owners = (node["target-membership"] as? [String] ?? []).sorted()
            #expect(owners == expected.owners.sorted(), "\(path) is owned by \(owners)")
            for owner in owners {
                #expect(phases[owner]?.contains("compile-sources") == true, "\(path): \(owner) has no compile-sources phase, so it compiles nothing of this folder")
            }
            var exceptions: [String] = []
            for exception in node["membership-exceptions"] as? [Node] ?? [] {
                let target = exception["target"] as? String ?? "?"
                let inclusions = exception["inclusions"] as? [String] ?? []
                exceptions += inclusions.map { "\(target) includes \($0)" }
                // A non-source file a target includes ships as a resource of it
                for file in inclusions where !Self.sourceExtensions.contains((file as NSString).pathExtension) {
                    #expect(phases[target]?.contains("resources") == true, "\(path): \(target) includes \(file) but has no resources phase")
                }
                exceptions += (exception["exclusions"] as? [String] ?? []).map { "\(target) excludes \($0)" }
            }
            #expect(exceptions.sorted() == expected.exceptions.sorted(), "\(path) has the exceptions \(exceptions.sorted())")
        }
    }

    // MARK: Languages

    /// `localizations.supported` replaces what XcodeGen derived from the catalog.
    @Test func knownRegionsMatchTheCatalog() throws {
        let localizations = try #require(try project()["localizations"] as? Node)
        #expect(localizations["development"] as? String == "en")
        let supported = try #require(localizations["supported"] as? [String])
        #expect(Set(supported).subtracting(["Base"]) == Set(LocalizationCatalogTests.languages))
        #expect(supported.contains("Base"))
    }
}
