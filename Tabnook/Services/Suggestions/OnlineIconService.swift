//
//  OnlineIconService.swift
//  Tabnook
//
//  Created by Laurens Karpf on 12.08.2026.
//

import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct OnlineIconResult: Identifiable, Hashable, Sendable {
    let id: URL
    let url: URL
    let data: Data
    let score: Int
}

enum OnlineIconServiceError: LocalizedError {
    case invalidResponse
    case noCandidates
    case invalidImage
    
    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return String(localized: "Unable to read website icon data.")
        case .noCandidates:
            return String(localized: "No online icons found.")
        case .invalidImage:
            return String(localized: "Downloaded icon is not a valid image.")
        }
    }
}

actor OnlineIconCache {
    private struct Entry {
        let results: [OnlineIconResult]
        let storedAt: Date
    }

    private var entries: [URL: Entry] = [:]
    private let ttl: TimeInterval
    private let maxEntries: Int

    init(
        ttl: TimeInterval = 600,
        maxEntries: Int = 64
    ) {
        self.ttl = ttl
        self.maxEntries = maxEntries
    }

    func get(for url: URL) -> [OnlineIconResult]? {
        guard let entry = entries[url] else {
            return nil
        }

        if Date().timeIntervalSince(entry.storedAt) > ttl {
            entries.removeValue(forKey: url)
            return nil
        }

        return entry.results
    }

    func set(_ results: [OnlineIconResult], for url: URL) {
        guard !results.isEmpty else {
            return
        }

        if entries.count >= maxEntries, entries[url] == nil {
            if let oldestKey = entries.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
                entries.removeValue(forKey: oldestKey)
            }
        }

        entries[url] = Entry(results: results, storedAt: Date())
    }
}

struct OnlineIconService: Sendable {
    static let shared = OnlineIconService(cache: OnlineIconCache())

    private static let maxConcurrentDownloads = 6
    private static let maxDownloadAttempts = 30
    private static let maxResults = 12
    private static let fallbackSkipThreshold = 4
    private static let fallbackStopThreshold = 6

    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 3.5
        configuration.timeoutIntervalForResource = 7
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.urlCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 64 * 1024 * 1024
        )
        return URLSession(configuration: configuration)
    }()

    private let session: any URLSessioning
    private let parser: WebsiteIconParser
    private let externalProviders: [any ExternalIconProvider]
    private let cache: OnlineIconCache?
    
    init(
        session: any URLSessioning = OnlineIconService.defaultSession,
        parser: WebsiteIconParser = WebsiteIconParser(),
        externalProviders: [any ExternalIconProvider] = [
            AppStoreIconProvider(session: OnlineIconService.defaultSession),
            GoogleFaviconProvider(),
            DuckDuckGoFaviconProvider(),
            WikimediaLogoProvider(session: OnlineIconService.defaultSession)
        ],
        cache: OnlineIconCache? = nil
    ) {
        self.session = session
        self.parser = parser
        self.externalProviders = externalProviders
        self.cache = cache
    }
    
    private func secureURL(
        _ url: URL
    ) -> URL {
        guard
            url.scheme?.lowercased() == "http",
            var components = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
            )
        else {
            return url
        }

        components.scheme = "https"

        return components.url ?? url
    }
    
    func stream(
        websiteURL: URL
    ) -> AsyncThrowingStream<OnlineIconResult, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let websiteURL = secureURL(
                    websiteURL
                )

                do {
                    try Task.checkCancellation()

                    if let cached = await cache?.get(for: websiteURL) {
                        for result in cached {
                            try Task.checkCancellation()
                            continuation.yield(result)
                        }
                        continuation.finish()
                        return
                    }

                    let coordinator = DownloadCoordinator(
                        maxAttempts: Self.maxDownloadAttempts,
                        maxResults: Self.maxResults
                    )

                    let yieldResult: @Sendable (OnlineIconResult) -> Void = { result in
                        continuation.yield(result)
                    }

                    let primaryExternalProviders = externalProviders.filter { provider in
                        !(provider is GoogleFaviconProvider) && !(provider is DuckDuckGoFaviconProvider)
                    }
                    let fallbackExternalProviders = externalProviders.filter { provider in
                        (provider is GoogleFaviconProvider) || (provider is DuckDuckGoFaviconProvider)
                    }

                    // Wave 1: Concurrently fetch website HTML/manifest and primary external providers,
                    // streaming downloaded icons as soon as each source produces candidates.
                    await withTaskGroup(of: Void.self) { group in
                        group.addTask {
                            guard !Task.isCancelled else { return }
                            guard let html = try? await fetchHTML(from: websiteURL) else {
                                return
                            }

                            let parsed = parser.parse(
                                from: html,
                                baseURL: websiteURL
                            )

                            await withTaskGroup(of: Void.self) { siteGroup in
                                if !parsed.candidates.isEmpty {
                                    siteGroup.addTask {
                                        await downloadBatch(
                                            parsed.candidates,
                                            coordinator: coordinator,
                                            onResult: yieldResult
                                        )
                                    }
                                }

                                if let manifestURL = parsed.manifestURL {
                                    siteGroup.addTask {
                                        guard !Task.isCancelled else { return }
                                        guard let manifestCandidates = try? await fetchManifestIcons(
                                            from: manifestURL
                                        ), !manifestCandidates.isEmpty else {
                                            return
                                        }

                                        await downloadBatch(
                                            manifestCandidates,
                                            coordinator: coordinator,
                                            onResult: yieldResult
                                        )
                                    }
                                }
                            }
                        }

                        for provider in primaryExternalProviders {
                            group.addTask {
                                guard !Task.isCancelled else { return }
                                let providerCandidates = await provider.candidates(
                                    for: websiteURL
                                )
                                guard !providerCandidates.isEmpty else { return }
                                await downloadBatch(
                                    providerCandidates,
                                    coordinator: coordinator,
                                    onResult: yieldResult
                                )
                            }
                        }
                    }

                    try Task.checkCancellation()

                    // Wave 2: Low-priority favicon services (Google/DuckDuckGo)
                    if !fallbackExternalProviders.isEmpty,
                       await coordinator.currentAcceptedCount() < Self.maxResults {
                        var faviconCandidates: [IconCandidate] = []
                        for provider in fallbackExternalProviders {
                            faviconCandidates.append(
                                contentsOf: await provider.candidates(for: websiteURL)
                            )
                        }
                        if !faviconCandidates.isEmpty {
                            await downloadBatch(
                                faviconCandidates,
                                coordinator: coordinator,
                                onResult: yieldResult
                            )
                        }
                    }

                    try Task.checkCancellation()

                    // Wave 3: Speculative root fallback paths only when few icons were found
                    if await coordinator.currentAcceptedCount() < Self.fallbackSkipThreshold {
                        await downloadBatch(
                            fallbackCandidates(websiteURL),
                            coordinator: coordinator,
                            stopWhenAcceptedReaches: Self.fallbackStopThreshold,
                            onResult: yieldResult
                        )
                    }

                    try Task.checkCancellation()

                    let finalResults = await coordinator.snapshotResults()
                    if !finalResults.isEmpty {
                        await cache?.set(finalResults, for: websiteURL)
                    }

                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(
                        throwing: error
                    )
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
    
    private func fetchHTML(
        from url: URL
    ) async throws -> String {
        var request = URLRequest(url: url)
        
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        
        request.setValue(
            "text/html,application/xhtml+xml",
            forHTTPHeaderField: "Accept"
        )
        
        let (data, response) = try await session.data(
            for: request
        )
        
        guard
            let http = response as? HTTPURLResponse,
            (200..<400).contains(http.statusCode)
        else {
            throw OnlineIconServiceError.invalidResponse
        }
        
        if let html = String(
            data: data,
            encoding: .utf8
        ) {
            return html
        }
        
        if let html = String(
            data: data,
            encoding: .isoLatin1
        ) {
            return html
        }
        
        throw OnlineIconServiceError.invalidResponse
    }
    
    private func fetchManifestIcons(
        from url: URL
    ) async throws -> [IconCandidate] {
        let request = URLRequest(url: url)
        
        let (data, _) = try await session.data(
            for: request
        )
        
        guard let manifest = try? JSONDecoder().decode(
            WebManifest.self,
            from: data
        )
        else {
            return []
        }
        
        return manifest.icons.compactMap { icon in
            guard let iconURL = URL(
                string: icon.src,
                relativeTo: url
            )?.absoluteURL
            else {
                return nil
            }
            
            return IconCandidate(
                url: iconURL,
                source: .manifest,
                score: score(
                    sizes: icon.sizes,
                    purpose: icon.purpose
                ),
                declaredSize: declaredSize(
                    icon.sizes
                )
            )
        }
    }
    
    private func fallbackCandidates(
        _ url: URL
    ) -> [IconCandidate] {
        guard let host = url.host, !host.isEmpty else {
            return []
        }
        var components = URLComponents()
        components.scheme = url.scheme ?? "https"
        components.host = host
        components.port = url.port
        guard let origin = components.url else {
            return []
        }
        
        return [
            "/apple-touch-icon.png",
            "/apple-touch-icon-180x180.png",
            "/favicon.ico",
            "/favicon.png",
            "/apple-touch-icon-precomposed.png",
            "/android-chrome-512x512.png",
            "/android-chrome-192x192.png",
            "/apple-touch-icon-152x152.png",
            "/web-app-manifest-512x512.png",
            "/web-app-manifest-192x192.png",
            "/favicon-512x512.png",
            "/favicon-192x192.png",
            "/favicon-96x96.png",
            "/mstile-310x310.png",
            "/mstile-150x150.png",
            "/icon-512.png",
            "/icon-192.png",
            "/icon.png",
            "/icons/icon-512.png",
            "/icons/icon-192.png",
            "/logo-512.png",
            "/logo.png"
        ]
            .compactMap {
                URL(
                    string: $0,
                    relativeTo: origin
                )?.absoluteURL
            }
            .map {
                IconCandidate(
                    url: $0,
                    source: .fallback,
                    score: 100
                )
            }
    }

    private func downloadBatch(
        _ candidates: [IconCandidate],
        coordinator: DownloadCoordinator,
        stopWhenAcceptedReaches stopThreshold: Int? = nil,
        onResult: @escaping @Sendable (OnlineIconResult) -> Void
    ) async {
        let prepared: [(candidate: IconCandidate, url: URL)] = candidates
            .sorted { rankedScore($0) > rankedScore($1) }
            .compactMap { candidate in
                let candidateURL = secureURL(candidate.url)
                guard !looksLikeBanner(candidateURL) else {
                    return nil
                }
                return (candidate, candidateURL)
            }

        let workItems = await coordinator.claim(
            prepared,
            stopWhenAcceptedReaches: stopThreshold
        )

        guard !workItems.isEmpty else {
            return
        }

        await withTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            let initialCount = min(Self.maxConcurrentDownloads, workItems.count)

            for _ in 0..<initialCount {
                let item = workItems[nextIndex]
                nextIndex += 1
                group.addTask {
                    await self.fetchAndProcess(
                        candidate: item.candidate,
                        url: item.url,
                        coordinator: coordinator,
                        stopWhenAcceptedReaches: stopThreshold,
                        onResult: onResult
                    )
                }
            }

            while await group.next() != nil {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }

                if await coordinator.shouldStop(stopWhenAcceptedReaches: stopThreshold) {
                    group.cancelAll()
                    break
                }

                if nextIndex < workItems.count {
                    let item = workItems[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await self.fetchAndProcess(
                            candidate: item.candidate,
                            url: item.url,
                            coordinator: coordinator,
                            stopWhenAcceptedReaches: stopThreshold,
                            onResult: onResult
                        )
                    }
                }
            }
        }
    }

    private func fetchAndProcess(
        candidate: IconCandidate,
        url candidateURL: URL,
        coordinator: DownloadCoordinator,
        stopWhenAcceptedReaches stopThreshold: Int?,
        onResult: @escaping @Sendable (OnlineIconResult) -> Void
    ) async {
        guard !Task.isCancelled else { return }

        guard
            let (data, response) = try? await session.data(
                for: URLRequest(url: candidateURL)
            ),
            !Task.isCancelled,
            let http = response as? HTTPURLResponse,
            (200..<400).contains(http.statusCode),
            let inspected = inspectImage(data)
        else {
            return
        }

        let finalScore = rankedScore(candidate) + inspected.qualityScore

        let result = OnlineIconResult(
            id: candidateURL,
            url: candidateURL,
            data: data,
            score: finalScore
        )

        if await coordinator.tryAccept(
            result: result,
            hash: inspected.perceptualHash,
            stopWhenAcceptedReaches: stopThreshold
        ) {
            onResult(result)
        }
    }
    
    private func looksLikeBanner(
        _ url: URL
    ) -> Bool {
        let value = url.absoluteString.lowercased()

        return [
            "banner",
            "poster",
            "hero",
            "cover",
            "social",
            "og-image"
        ]
        .contains {
            value.contains($0)
        }
    }

    private struct InspectedImage: Sendable {
        let qualityScore: Int
        let perceptualHash: UInt64
    }

    private func inspectImage(
        _ data: Data
    ) -> InspectedImage? {
        // Reject PDF
        if data.starts(with: Data("%PDF".utf8)) {
            return nil
        }

        guard
            let source = CGImageSourceCreateWithData(
                data as CFData,
                nil
            ),
            let type = CGImageSourceGetType(source),
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source,
                0,
                nil
            ) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            return nil
        }

        let supportedTypes: Set<CFString> = [
            UTType.png.identifier as CFString,
            UTType.jpeg.identifier as CFString,
            UTType.ico.identifier as CFString,
            "org.webmproject.webp" as CFString
        ]

        guard supportedTypes.contains(type), width == height else {
            return nil
        }

        guard
            let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 64,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ] as CFDictionary
            )
        else {
            return nil
        }

        let hashWidth = 8
        let hashHeight = 8
        var pixels = [UInt8](
            repeating: 0,
            count: hashWidth * hashHeight
        )

        guard let context = CGContext(
            data: &pixels,
            width: hashWidth,
            height: hashHeight,
            bitsPerComponent: 8,
            bytesPerRow: hashWidth,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
        else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(
            image,
            in: CGRect(
                x: 0,
                y: 0,
                width: hashWidth,
                height: hashHeight
            )
        )

        let average = pixels.reduce(0) {
            $0 + Int($1)
        } / pixels.count

        var hash: UInt64 = 0

        for (index, pixel) in pixels.enumerated()
        where Int(pixel) >= average {
            hash |= UInt64(1) << UInt64(index)
        }

        let qualityScore: Int
        switch width {
        case 512...:
            qualityScore = 300
        case 256...:
            qualityScore = 200
        case 128...:
            qualityScore = 100
        default:
            qualityScore = 0
        }

        return InspectedImage(
            qualityScore: qualityScore,
            perceptualHash: hash
        )
    }
    
    private func sourceScore(
        _ source: IconCandidate.Source
    ) -> Int {
        switch source {
        case .manifest:
            return 1000
            
        case .appleTouchIcon:
            return 900
            
        case .microsoftTile:
            return 850
            
        case .favicon:
            return 600
            
        case .appStore:
            return 800

        case .playStore:
            return 750
            
        case .wikimedia:
            return 450
            
        case .imageSource:
            return 250

        case .openGraph:
            return 100

        case .twitterCard:
            return 50
            
        case .googleFavicon:
            return 200
            
        case .duckDuckGoFavicon:
            return 180
            
        case .fallback:
            return 100
        }
    }
    
    private func score(
        sizes: String?,
        purpose: String?
    ) -> Int {
        let size = declaredSize(sizes)
        
        var score: Int
        
        switch size {
        case let value? where value >= 512:
            score = 700
            
        case let value? where value >= 256:
            score = 650
            
        case let value? where value >= 192:
            score = 600
            
        case let value? where value >= 180:
            score = 550
            
        case let value? where value >= 128:
            score = 500
            
        case let value? where value >= 64:
            score = 450
            
        default:
            score = 350
        }
        
        if purpose?
            .lowercased()
            .split(separator: " ")
            .contains("maskable") == true {
            score += 150
        }
        
        return score
    }
    
    private func rankedScore(
        _ candidate: IconCandidate
    ) -> Int {
        sourceScore(candidate.source)
        + candidate.score
        + candidate.confidence
        + (candidate.declaredSize ?? 0)
    }
    
    private func declaredSize(
        _ sizes: String?
    ) -> Int? {
        guard let sizes else {
            return nil
        }
        
        return sizes
            .split(whereSeparator: \.isWhitespace)
            .compactMap { size -> Int? in
                let components = size.split(separator: "x")
                
                guard
                    components.count == 2,
                    let width = Int(components[0]),
                    let height = Int(components[1]),
                    width == height
                else {
                    return nil
                }
                
                return width
            }
            .max()
    }
}

private actor DownloadCoordinator {
    private let maxAttempts: Int
    private let maxResults: Int
    private var seenURLs = Set<URL>()
    private var perceptualHashes: [UInt64] = []
    private var acceptedResults: [OnlineIconResult] = []
    private var attemptedCount = 0

    init(maxAttempts: Int, maxResults: Int) {
        self.maxAttempts = maxAttempts
        self.maxResults = maxResults
    }

    func claim(
        _ items: [(candidate: IconCandidate, url: URL)],
        stopWhenAcceptedReaches stopThreshold: Int?
    ) -> [(candidate: IconCandidate, url: URL)] {
        guard !shouldStop(stopWhenAcceptedReaches: stopThreshold) else {
            return []
        }

        var claimed: [(candidate: IconCandidate, url: URL)] = []

        for item in items {
            guard attemptedCount < maxAttempts else {
                break
            }
            guard seenURLs.insert(item.url).inserted else {
                continue
            }
            attemptedCount += 1
            claimed.append(item)
        }

        return claimed
    }

    func tryAccept(
        result: OnlineIconResult,
        hash: UInt64,
        stopWhenAcceptedReaches stopThreshold: Int?
    ) -> Bool {
        guard !shouldStop(stopWhenAcceptedReaches: stopThreshold) else {
            return false
        }

        let isVisualDuplicate = perceptualHashes.contains { existingHash in
            (existingHash ^ hash).nonzeroBitCount <= 6
        }

        guard !isVisualDuplicate else {
            return false
        }

        perceptualHashes.append(hash)
        acceptedResults.append(result)
        return true
    }

    func shouldStop(stopWhenAcceptedReaches stopThreshold: Int?) -> Bool {
        let limit = min(maxResults, stopThreshold ?? maxResults)
        return acceptedResults.count >= limit
    }

    func currentAcceptedCount() -> Int {
        acceptedResults.count
    }

    func snapshotResults() -> [OnlineIconResult] {
        acceptedResults
    }
}

private struct WebManifest: Decodable {
    let icons: [WebManifestIcon]
}

private struct WebManifestIcon: Decodable {
    let src: String
    let sizes: String?
    let purpose: String?
    let type: String?
}
