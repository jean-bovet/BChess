import Foundation
import Testing
@testable import BChess

extension MacGallerySuites {

    /// The measurement behind the `gallery: boundaries` line (`BChessGalleryTests/GalleryBoundaries.swift`). It registers a
    /// process-wide `URLProtocol`, so it lives in the serialized `MacGallerySuites`.
    @MainActor @Suite struct GalleryBoundariesTests {
        static let zeroLine = "gallery: boundaries settings=0 library=0 network=0"

        private struct Scratch {
            let defaults: UserDefaults
            let folder: URL
            private let suiteName: String

            init() throws {
                suiteName = "GalleryBoundariesTests-\(UUID().uuidString)"
                defaults = try #require(UserDefaults(suiteName: suiteName))
                folder = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }

            func remove() {
                defaults.removePersistentDomain(forName: suiteName)
                try? FileManager.default.removeItem(at: folder)
            }
        }

        private static func state(_ pgn: String = "*") -> GameState { GameState(pgn: pgn) }

        @Test("a run that crosses nothing prints the zero line")
        func crossesNothing() throws {
            let measured = try Scratch()
            let other = try Scratch()
            defer { measured.remove(); other.remove() }

            let boundaries = try GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            NewGame().remember(in: other.defaults)
            try GameLibrary(directory: other.folder, defaults: other.defaults).create(Self.state())
            let counters = try boundaries.end()

            #expect(counters.line == Self.zeroLine)
            #expect(counters == .zero)
            #expect(!boundaries.isRegistered)
        }

        @Test("each crossing reaches the line, through the production writers")
        func everyCrossingIsCounted() async throws {
            let measured = try Scratch()
            defer { measured.remove() }

            let boundaries = try GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            NewGame().remember(in: measured.defaults)
            try GameLibrary(directory: measured.folder, defaults: measured.defaults).create(Self.state())
            let error = await #expect(throws: URLError.self) {
                _ = try await URLSession.shared.data(from: try #require(URL(string: "https://gallery.invalid/")))
            }
            #expect(error?.code == .notConnectedToInternet)
            let counters = try boundaries.end()

            #expect(counters.line == "gallery: boundaries settings=5 library=1 network=1")
        }

        @Test("every saved key is counted", arguments: GalleryBoundaries.savedKeys)
        func savedKeyIsCounted(key: String) throws {
            let measured = try Scratch()
            defer { measured.remove() }

            let boundaries = try GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            measured.defaults.set("changed", forKey: key)
            let counters = try boundaries.end()

            #expect(counters == GalleryBoundaries.Counters(settings: 1, library: 0, network: 0))
        }

        @Test("the saved keys are the four settings and the New Game keys, plus three named by literal")
        func savedKeysList() {
            let keys = GalleryBoundaries.savedKeys
            #expect(keys.count == 12)
            #expect(Set(keys).count == 12)
            for key in [AppSettings.showCoordinatesKey, AppSettings.showLegalMovesKey, AppSettings.highlightLastMoveKey,
                        AppSettings.themeKey] + AppSettings.newGameKeys {
                #expect(keys.contains(key))
            }
        }

        @Test("the last opened game, written by the library itself, is counted")
        func lastOpenedNameIsCounted() throws {
            let measured = try Scratch()
            defer { measured.remove() }

            let boundaries = try GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            GameLibrary(directory: measured.folder, defaults: measured.defaults).lastOpenedName = "Game.bchess"
            let counters = try boundaries.end()

            #expect(counters.settings == 1)
        }

        @Test("a changed and a removed library entry are counted")
        func changedAndRemovedEntries() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }
            let library = GameLibrary(directory: scratch.folder, defaults: scratch.defaults)
            let file = try library.create(Self.state())

            let saving = try GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            try library.save(Self.state("1. e4 e5 *"), to: file)
            #expect(try saving.end().library == 1)

            let deleting = try GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            try library.delete(file)
            #expect(try deleting.end().library == 1)
        }

        @Test("a file created, saved and deleted inside one measurement leaves nothing to count")
        func sameValuePutBackIsNotSeen() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }
            let library = GameLibrary(directory: scratch.folder, defaults: scratch.defaults)

            let boundaries = try GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            let file = try library.create(Self.state())
            try library.save(Self.state("1. e4 *"), to: file)
            try library.delete(file)

            #expect(try boundaries.end().library == 0)
        }

        @Test("an unreadable library fails the measurement instead of reading as empty")
        func unreadableLibraryThrows() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }
            // A folder that is a file cannot be listed
            let notAFolder = scratch.folder.appendingPathComponent("file")
            try Data("x".utf8).write(to: notAFolder)
            #expect(throws: CocoaError.self) {
                _ = try GalleryBoundaries(defaults: scratch.defaults, library: notAFolder)
            }

            // Readable at the start, unreadable at the end: end() throws and leaves nothing registered
            let folder = scratch.folder.appendingPathComponent("library", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let boundaries = try GalleryBoundaries(defaults: scratch.defaults, library: folder)
            try FileManager.default.removeItem(at: folder)
            try Data("x".utf8).write(to: folder)
            #expect(throws: CocoaError.self) { _ = try boundaries.end() }
            #expect(!boundaries.isRegistered)
        }

        @Test("a library folder behind a parent that cannot be searched fails the measurement")
        func inaccessibleParentThrows() throws {
            let scratch = try Scratch()
            let parent = scratch.folder.appendingPathComponent("locked", isDirectory: true)
            let library = parent.appendingPathComponent("library", isDirectory: true)
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: parent.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
                scratch.remove()
            }
            // The precondition: this process really is kept out (not root, chmod effective)
            try #require(!FileManager.default.isReadableFile(atPath: parent.path))
            #expect(throws: CocoaError.self) {
                _ = try GalleryBoundaries(defaults: scratch.defaults, library: library)
            }
        }

        @Test("a library folder that does not exist is empty")
        func missingLibraryIsEmpty() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }
            let missing = scratch.folder.appendingPathComponent("missing", isDirectory: true)
            let boundaries = try GalleryBoundaries(defaults: scratch.defaults, library: missing)
            #expect(try boundaries.end() == .zero)
        }

        @Test("a run that throws leaves nothing registered")
        func cancelUnregisters() async throws {
            let scratch = try Scratch()
            defer { scratch.remove() }

            let cancelled = try GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            #expect(cancelled.isRegistered)
            cancelled.cancel()
            #expect(!cancelled.isRegistered)
            // The protocol is really gone: a request to this machine's own closed port (it never leaves the Mac) is
            // not seen by it. With the class still registered, it would be counted and refused.
            let before = GalleryNetworkBoundary.count
            _ = try? await URLSession.shared.data(from: try #require(URL(string: "http://127.0.0.1:1/")))
            #expect(GalleryNetworkBoundary.count == before)
            // A second cancel does nothing
            cancelled.cancel()
            #expect(!cancelled.isRegistered)
        }
    }
}
