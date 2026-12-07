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
