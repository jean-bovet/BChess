import Foundation
@testable import BChess

/// While registered, counts and refuses every `http` / `https` request that reaches `URLSession.shared`.
/// Not seen: a session with its own configuration (the app has no `URLSession` at all).
final class GalleryNetworkBoundary: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var refused = 0

    static var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return refused
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let scheme = request.url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.refused += 1
        Self.lock.unlock()
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

/// Measures what a gallery render does to the app's real stores and to the network, and prints the result as one line,
/// `gallery: boundaries settings=<n> library=<n> network=<n>` (`Counters.line`), which `scripts/snapshot-*.sh` read and
/// require to be all zeros. Shared by both gallery targets (iOS and Mac), like `GalleryFixtures.swift`.
///
/// - `settings`: how many of the app's saved keys (`savedKeys`) hold another value in `defaults` at `end()` than at `init`.
/// - `library`: how many top-level entries of the `library` folder were added, removed or modified (name, modification
///   date or size).
/// - `network`: the requests the boundary refused in between.
///
/// The scenarios isolate themselves (scratch suites, scratch libraries); this adds detection around that, it isolates
/// nothing. It does not cover the host's launch, which runs before any test starts. Not seen: a saved key added later
/// and not listed in `savedKeys`, a write that puts the same value back, a write after `end()`. It catches a leak, not
/// an adversary.
@MainActor
final class GalleryBoundaries {
    struct Counters: Equatable, Sendable {
        var settings = 0
        var library = 0
        var network = 0

        static let zero = Counters()

        var line: String { "gallery: boundaries settings=\(settings) library=\(library) network=\(network)" }
    }

    /// Every key the app saves: the four of `AppSettings`, the New Game choice, and the three the app names by literal
    /// (`ContentView`'s `@AppStorage` pair and `GameLibrary`'s last opened game).
    nonisolated static let savedKeys: [String] = [
        AppSettings.showCoordinatesKey, AppSettings.showLegalMovesKey, AppSettings.highlightLastMoveKey, AppSettings.themeKey,
    ] + AppSettings.newGameKeys + ["showEngine", "showEngineStatistics", "lastOpenedGame"]

    private struct Entry: Equatable {
        var modified: Date?
        var size: Int?
    }

    private let defaults: UserDefaults
    private let library: URL
    private let settingsAtStart: [String: NSObject?]
    private let libraryAtStart: [String: Entry]
    private let networkAtStart: Int
    private(set) var isRegistered = false

    /// Throws when the library folder exists but cannot be listed or read: an unmeasured boundary must fail the run, not
    /// read as "nothing changed". A folder that does not exist is empty.
    init(defaults: UserDefaults = .standard, library: URL = .documentsDirectory) throws {
        self.defaults = defaults
        self.library = library
        settingsAtStart = Self.settings(in: defaults)
        libraryAtStart = try Self.entries(in: library)
        networkAtStart = GalleryNetworkBoundary.count
        URLProtocol.registerClass(GalleryNetworkBoundary.self)
        isRegistered = true
    }

    /// Reads the stores again, unregisters the network boundary and returns the counters.
    /// Throws, after unregistering, when the library folder can no longer be read (see `init`).
    func end() throws -> Counters {
        defer { cancel() }
        let settingsNow = Self.settings(in: defaults)
        let libraryNow = try Self.entries(in: library)
        let networkNow = GalleryNetworkBoundary.count
        let changedKeys = Self.savedKeys.filter { !Self.same(settingsAtStart[$0] ?? nil, settingsNow[$0] ?? nil) }
        let changedNames = Set(libraryAtStart.keys).union(libraryNow.keys).filter { libraryAtStart[$0] != libraryNow[$0] }
        return Counters(settings: changedKeys.count, library: changedNames.count, network: networkNow - networkAtStart)
    }

    /// Unregisters without reading, for a `defer`: a run that throws leaves nothing registered. A second call does nothing.
    func cancel() {
        guard isRegistered else { return }
        URLProtocol.unregisterClass(GalleryNetworkBoundary.self)
        isRegistered = false
    }

    private static func settings(in defaults: UserDefaults) -> [String: NSObject?] {
        var values: [String: NSObject?] = [:]
        for key in savedKeys { values[key] = defaults.object(forKey: key) as? NSObject }
        return values
    }

    private static func same(_ a: NSObject?, _ b: NSObject?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return a.isEqual(b)
        default: return false
        }
    }

    private static func entries(in folder: URL) throws -> [String: Entry] {
        // Listed directly: only "no such file" is an empty library. `fileExists` also says no when a permission
        // keeps it from looking, which would hide an unmeasured boundary.
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return [:]
        }
        var found: [String: Entry] = [:]
        for url in urls {
            // The file manager, not cached URL resource values: a rewritten file must read as rewritten.
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            found[url.lastPathComponent] = Entry(modified: attributes[.modificationDate] as? Date,
                                                 size: (attributes[.size] as? NSNumber)?.intValue)
        }
        return found
    }
}
