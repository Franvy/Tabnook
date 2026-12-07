//
//  OnlineIconServiceTests.swift
//  TabnookTests
//
//  Created by Laurens Karpf on 12.08.2026.
//

import Foundation
import AppKit
import Testing

@testable import Tabnook

struct OnlineIconServiceTests {
    @Test
    func returnsDownloadedCandidates() async throws {
        let websiteURL = URL(
            string: "https://example.com"
        )!

        let iconURL = URL(
            string: "https://example.com/icon.png"
        )!

        let session = MockURLSession(
            responses: [
                websiteURL: (
                    Data(
                        """
                        <link rel="apple-touch-icon" href="/icon.png">
                        """.utf8
                    ),
                    HTTPURLResponse(
                        url: websiteURL,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: nil
                    )!
                ),
                iconURL: (
                    try makeTestPNG(),
                    HTTPURLResponse(
                        url: iconURL,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: nil
                    )!
                )
            ]
        )

        let service = OnlineIconService(
            session: session
        )

        var results: [OnlineIconResult] = []

        for try await result in service.stream(
            websiteURL: websiteURL
        ) {
            results.append(result)
        }

        #expect(results.count == 1)
        #expect(results[0].url == iconURL)
    }

    @Test
    func styleMeaningTextResolvesLocalizedLabel() {
        let paths = SafariPaths(safari: URL(fileURLWithPath: "/tmp/tabnook-test-safari"))
        let site = Site(host: "example.com", style: .glassSmall, paths: paths)
        let text = site.styleMeaningText
        #expect(text.hasPrefix("glassSmall / "))
        #expect(!text.contains("LocalizedStringResource"))
    }

    @Test
    func bookmarksReaderHandlesDuplicateAndEmptyFolders() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabnook-bookmarks-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let plist: [String: Any] = [
            "Title": "",
            "WebBookmarkType": "WebBookmarkTypeList",
            "Children": [
                [
                    "Title": "BookmarksBar",
                    "WebBookmarkType": "WebBookmarkTypeList",
                    "Children": [
                        [
                            "Title": "Work",
                            "WebBookmarkType": "WebBookmarkTypeList",
                            "Children": [
                                [
                                    "WebBookmarkType": "WebBookmarkTypeLeaf",
                                    "URLString": "https://apple.com",
                                    "URIDictionary": ["title": "Apple"]
                                ]
                            ]
                        ],
                        [
                            "Title": "Work",
                            "WebBookmarkType": "WebBookmarkTypeList",
                            "Children": []
                        ],
                        [
                            "Title": "EmptyNoChildren",
                            "WebBookmarkType": "WebBookmarkTypeList"
                        ]
                    ]
                ]
            ]
        ]

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try data.write(to: tempDir.appendingPathComponent("Bookmarks.plist"))

        let result = try BookmarksReader.loadFavorites(paths: SafariPaths(safari: tempDir))
        let folders = result.rootItems.compactMap { item -> FavoriteFolder? in
            if case .folder(let folder) = item { return folder }
            return nil
        }

        #expect(folders.count == 3)
        #expect(Set(folders.map { $0.id }).count == 3)
        #expect(folders.map { $0.bookmarksBarIndex } == [0, 1, 2])
        #expect(folders[2].title == "EmptyNoChildren")
        #expect(folders[2].items.isEmpty)
    }

    @Test
    func appLanguagePersistsAndResetsAppleLanguages() throws {
        let suiteName = "com.franvy.Tabnook.languageTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(AppLanguage.current(in: defaults, domainName: suiteName) == .system)

        AppLanguage.english.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suiteName) == .english)

        AppLanguage.simplifiedChinese.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suiteName) == .simplifiedChinese)

        AppLanguage.german.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suiteName) == .german)

        AppLanguage.system.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suiteName) == .system)
    }

    @Test
    func bookmarksWriterRenamesBookmarkInsideNestedFolder() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabnook-rename-folder-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let plist: [String: Any] = [
            "Title": "",
            "WebBookmarkType": "WebBookmarkTypeList",
            "Children": [
                [
                    "Title": "BookmarksBar",
                    "WebBookmarkType": "WebBookmarkTypeList",
                    "Children": [
                        [
                            "Title": "Work",
                            "WebBookmarkType": "WebBookmarkTypeList",
                            "Children": [
                                [
                                    "Title": "Nested",
                                    "WebBookmarkType": "WebBookmarkTypeList",
                                    "Children": [
                                        [
                                            "WebBookmarkType": "WebBookmarkTypeLeaf",
                                            "WebBookmarkUUID": "NESTED-UUID-1",
                                            "URLString": "https://nested.example.com",
                                            "URIDictionary": ["title": "Old Nested"]
                                        ],
                                        [
                                            "WebBookmarkType": "WebBookmarkTypeLeaf",
                                            "URLString": "https://nouuid.example.com",
                                            "URIDictionary": ["title": "Old NoUUID"]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try data.write(to: tempDir.appendingPathComponent("Bookmarks.plist"))
        let paths = SafariPaths(safari: tempDir)

        let before = try BookmarksReader.loadFavorites(paths: paths)
        let nestedUUID = try #require(before.bookmarks.first(where: { $0.urlString == "https://nested.example.com" }))
        let nestedNoUUID = try #require(before.bookmarks.first(where: { $0.urlString == "https://nouuid.example.com" }))

        try BookmarksWriter.renameFavorite(nestedUUID, newTitle: "New Nested", paths: paths)
        try BookmarksWriter.renameFavorite(nestedNoUUID, newTitle: "New NoUUID", paths: paths)

        let after = try BookmarksReader.loadFavorites(paths: paths)
        #expect(after.bookmarks.first(where: { $0.urlString == "https://nested.example.com" })?.title == "New Nested")
        #expect(after.bookmarks.first(where: { $0.urlString == "https://nouuid.example.com" })?.title == "New NoUUID")
    }

    @Test
    func iconStoreWritesIconWhenImagesDirectoryMissing() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabnook-iconstore-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let paths = SafariPaths(safari: tempDir)
        let store = IconStore(paths: paths)
        let site = Site(host: "example.com", style: .glassSmall, paths: paths)
        let png = try makeTestPNG()

        #expect(!FileManager.default.fileExists(atPath: paths.images.path))
        let written = try store.writeIcon(data: png, for: site)
        #expect(!written.isEmpty)
        #expect(FileManager.default.fileExists(atPath: site.iconURL.path))
    }

    @Test
    func backupStoreSetRootURLSameDirectoryPreservesExistingIcons() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabnook-backup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let previousBookmark = UserDefaults.standard.data(forKey: BackupPaths.bookmarkDefaultsKey)
        defer {
            if let previousBookmark {
                UserDefaults.standard.set(previousBookmark, forKey: BackupPaths.bookmarkDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: BackupPaths.bookmarkDefaultsKey)
            }
            try? FileManager.default.removeItem(at: tempDir)
        }

        let backupDir = tempDir.appendingPathComponent("MyBackup", isDirectory: true)
        let backup = BackupStore(safariPaths: SafariPaths(safari: tempDir))
        try await backup.setRootURL(backupDir, migrateExisting: false)

        let png = try makeTestPNG()
        let entry = try await backup.recordBackup(host: "example.com", pngData: png, md5: "ABCDEF", sourceKind: .dropData)
        let iconFile = backupDir.appendingPathComponent("Icons/ABCDEF.png")
        #expect(FileManager.default.fileExists(atPath: iconFile.path))
        #expect(entry.sizeBytes == png.count)

        // Picking the exact same folder with migrateExisting: true must NOT delete existing icons
        try await backup.setRootURL(backupDir, migrateExisting: true)
        #expect(FileManager.default.fileExists(atPath: iconFile.path))
    }

    @Test
    func onlineIconServiceAcceptsICOAndSkipsManifestDownload() async throws {
        let websiteURL = URL(string: "https://ico.example.com")!
        let icoURL = URL(string: "https://ico.example.com/favicon.ico")!

        let icoData = try makeTestICO()
        let session = MockURLSession(
            responses: [
                websiteURL: (
                    Data("""
                    <link rel="manifest" href="/manifest.json">
                    <link rel="icon" href="/favicon.ico">
                    """.utf8),
                    HTTPURLResponse(url: websiteURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                ),
                icoURL: (
                    icoData,
                    HTTPURLResponse(url: icoURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            ]
        )

        let service = OnlineIconService(session: session, externalProviders: [])
        var results: [OnlineIconResult] = []
        for try await result in service.stream(websiteURL: websiteURL) {
            results.append(result)
        }

        #expect(results.count == 1)
        #expect(results[0].url == icoURL)
    }

    @Test
    func onlineIconServiceStreamsHTMLIconBeforeSlowExternalProviderFinishes() async throws {
        let websiteURL = URL(string: "https://fast.example.com")!
        let iconURL = URL(string: "https://fast.example.com/icon.png")!

        let session = MockURLSession(
            responses: [
                websiteURL: (
                    Data("""
                    <link rel="apple-touch-icon" href="/icon.png">
                    """.utf8),
                    HTTPURLResponse(url: websiteURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                ),
                iconURL: (
                    try makeTestPNG(),
                    HTTPURLResponse(url: iconURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            ]
        )

        let slowProvider = SlowExternalProvider(delayNanoseconds: 600_000_000)
        let service = OnlineIconService(
            session: session,
            externalProviders: [slowProvider]
        )

        let start = ContinuousClock.now
        var firstURL: URL?
        for try await result in service.stream(websiteURL: websiteURL) {
            firstURL = result.url
            break
        }
        let elapsed = ContinuousClock.now - start

        #expect(firstURL == iconURL)
        #expect(elapsed < .milliseconds(450))
    }

    @Test
    func onlineIconServiceUsesMemoryCacheOnRepeatRequests() async throws {
        let websiteURL = URL(string: "https://cached.example.com")!
        let iconURL = URL(string: "https://cached.example.com/icon.png")!

        let session = CountingMockURLSession(
            responses: [
                websiteURL: (
                    Data("""
                    <link rel="apple-touch-icon" href="/icon.png">
                    """.utf8),
                    HTTPURLResponse(url: websiteURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                ),
                iconURL: (
                    try makeTestPNG(),
                    HTTPURLResponse(url: iconURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            ]
        )

        let cache = OnlineIconCache()
        let service = OnlineIconService(
            session: session,
            externalProviders: [],
            cache: cache
        )

        var firstPass: [OnlineIconResult] = []
        for try await result in service.stream(websiteURL: websiteURL) {
            firstPass.append(result)
        }
        let callsAfterFirst = await session.requestCount

        var secondPass: [OnlineIconResult] = []
        for try await result in service.stream(websiteURL: websiteURL) {
            secondPass.append(result)
        }
        let callsAfterSecond = await session.requestCount

        #expect(firstPass.count == 1)
        #expect(secondPass == firstPass)
        #expect(callsAfterFirst > 0)
        #expect(callsAfterSecond == callsAfterFirst)
    }

    @Test
    func wikimediaLogoProviderPrefersSquareThumbnailsAndSkipsNonSquare() async throws {
        let json = """
        {
          "query": {
            "pages": {
              "1": {
                "imageinfo": [{
                  "url": "https://upload.wikimedia.org/original-square.png",
                  "thumburl": "https://upload.wikimedia.org/thumb-512-square.png",
                  "width": 2048,
                  "height": 2048,
                  "thumbwidth": 512
                }]
              },
              "2": {
                "imageinfo": [{
                  "url": "https://upload.wikimedia.org/wide-banner.png",
                  "thumburl": "https://upload.wikimedia.org/thumb-wide.png",
                  "width": 1600,
                  "height": 900,
                  "thumbwidth": 512
                }]
              }
            }
          }
        }
        """

        let session = StaticJSONSession(data: Data(json.utf8))
        let provider = WikimediaLogoProvider(session: session)
        let candidates = await provider.candidates(for: URL(string: "https://acme.example.com")!)

        #expect(candidates.count == 1)
        #expect(candidates[0].url.absoluteString == "https://upload.wikimedia.org/thumb-512-square.png")
        #expect(candidates[0].declaredSize == 512)
    }
}

private func makeTestPNG() throws -> Data {
    let size = NSSize(
        width: 64,
        height: 64
    )

    let image = NSImage(
        size: size
    )

    image.lockFocus()

    NSColor.black.setFill()

    NSRect(
        origin: .zero,
        size: size
    )
    .fill()

    image.unlockFocus()

    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(
            data: tiff
          ),
          let png = bitmap.representation(
            using: .png,
            properties: [:]
          )
    else {
        throw CocoaError(
            .fileWriteUnknown
        )
    }

    return png
}

private func makeTestICO() throws -> Data {
    let png = try makeTestPNG()
    var ico = Data()
    // ICONDIR header: reserved (0), type (1 = ICO), count (1)
    ico.append(contentsOf: [0x00, 0x00, 0x01, 0x00, 0x01, 0x00])
    // ICONDIRENTRY: 64x64, 0 colors, reserved 0, planes 1, bpp 32, size, offset (22)
    ico.append(contentsOf: [64, 64, 0, 0, 1, 0, 32, 0])
    var size = UInt32(png.count).littleEndian
    withUnsafeBytes(of: &size) { ico.append(contentsOf: $0) }
    var offset = UInt32(22).littleEndian
    withUnsafeBytes(of: &offset) { ico.append(contentsOf: $0) }
    ico.append(png)
    return ico
}

private struct MockURLSession: URLSessioning {
    let responses: [URL: (Data, URLResponse)]

    func data(
        for request: URLRequest
    ) async throws -> (Data, URLResponse) {
        guard
            let url = request.url,
            let response = responses[url]
        else {
            throw URLError(.badURL)
        }

        return response
    }
}

private actor CountingMockURLSession: URLSessioning {
    private let responses: [URL: (Data, URLResponse)]
    private(set) var requestCount = 0

    init(responses: [URL: (Data, URLResponse)]) {
        self.responses = responses
    }

    func data(
        for request: URLRequest
    ) async throws -> (Data, URLResponse) {
        requestCount += 1
        guard
            let url = request.url,
            let response = responses[url]
        else {
            throw URLError(.badURL)
        }

        return response
    }
}

private struct SlowExternalProvider: ExternalIconProvider {
    let delayNanoseconds: UInt64

    func candidates(for websiteURL: URL) async -> [IconCandidate] {
        try? await Task.sleep(nanoseconds: delayNanoseconds)
        return []
    }
}

private struct StaticJSONSession: URLSessioning {
    let data: Data

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://commons.wikimedia.org")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}
