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

            let boundaries = GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            NewGame().remember(in: other.defaults)
            try GameLibrary(directory: other.folder, defaults: other.defaults).create(Self.state())
            let counters = boundaries.end()

            #expect(counters.line == Self.zeroLine)
            #expect(counters == .zero)
            #expect(!boundaries.isRegistered)
        }

        @Test("each crossing reaches the line, through the production writers")
        func everyCrossingIsCounted() async throws {
            let measured = try Scratch()
            defer { measured.remove() }

            let boundaries = GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            NewGame().remember(in: measured.defaults)
            try GameLibrary(directory: measured.folder, defaults: measured.defaults).create(Self.state())
            let error = await #expect(throws: URLError.self) {
                _ = try await URLSession.shared.data(from: try #require(URL(string: "https://gallery.invalid/")))
            }
            #expect(error?.code == .notConnectedToInternet)
            let counters = boundaries.end()

            #expect(counters.line == "gallery: boundaries settings=5 library=1 network=1")
        }

        @Test("every saved key is counted", arguments: GalleryBoundaries.savedKeys)
        func savedKeyIsCounted(key: String) throws {
            let measured = try Scratch()
            defer { measured.remove() }

            let boundaries = GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            measured.defaults.set("changed", forKey: key)
            let counters = boundaries.end()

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

            let boundaries = GalleryBoundaries(defaults: measured.defaults, library: measured.folder)
            GameLibrary(directory: measured.folder, defaults: measured.defaults).lastOpenedName = "Game.bchess"
            let counters = boundaries.end()

            #expect(counters.settings == 1)
        }

        @Test("a changed and a removed library entry are counted")
        func changedAndRemovedEntries() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }
            let library = GameLibrary(directory: scratch.folder, defaults: scratch.defaults)
            let file = try library.create(Self.state())

            let saving = GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            try library.save(Self.state("1. e4 e5 *"), to: file)
            #expect(saving.end().library == 1)

            let deleting = GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            try library.delete(file)
            #expect(deleting.end().library == 1)
        }

        @Test("a file created, saved and deleted inside one measurement leaves nothing to count")
        func sameValuePutBackIsNotSeen() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }
            let library = GameLibrary(directory: scratch.folder, defaults: scratch.defaults)

            let boundaries = GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            let file = try library.create(Self.state())
            try library.save(Self.state("1. e4 *"), to: file)
            try library.delete(file)

            #expect(boundaries.end().library == 0)
        }

        @Test("a run that throws leaves nothing registered")
        func cancelUnregisters() throws {
            let scratch = try Scratch()
            defer { scratch.remove() }

            let ended = GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            #expect(ended.isRegistered)
            _ = ended.end()
            #expect(!ended.isRegistered)

            let cancelled = GalleryBoundaries(defaults: scratch.defaults, library: scratch.folder)
            #expect(cancelled.isRegistered)
            cancelled.cancel()
            #expect(!cancelled.isRegistered)
            // A second cancel does nothing: the boundary is gone, a request would now reach the network.
            cancelled.cancel()
            #expect(!cancelled.isRegistered)
        }
    }
}
