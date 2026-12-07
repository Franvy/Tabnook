//
//  WebsiteIconParser.swift
//  Tabnook
//
//  Created by Laurens Karpf on 12.08.2026.
//

import Foundation

struct WebsiteIconParser: Sendable {
    private static let linkTagRegex = try! NSRegularExpression(
        pattern: #"<link\s+[^>]*>"#,
        options: [.caseInsensitive]
    )

    private static let metaTagRegex = try! NSRegularExpression(
        pattern: #"<meta\s+[^>]*>"#,
        options: [.caseInsensitive]
    )

    private static let attributeRegexes: [String: NSRegularExpression] = {
        let names = ["rel", "href", "as", "sizes", "property", "name", "itemprop", "content"]
        var map: [String: NSRegularExpression] = [:]
        for name in names {
            map[name] = try! NSRegularExpression(
                pattern: #"\#(name)\s*=\s*["']([^"']+)["']"#,
                options: [.caseInsensitive]
            )
        }
        return map
    }()

    func parse(
        from html: String,
        baseURL: URL
    ) -> (candidates: [IconCandidate], manifestURL: URL?) {
        let linkResults = parseLinkTags(
            html,
            baseURL: baseURL
        )

        let manifestURL = linkResults
            .first(where: { $0.source == .manifest })?
            .url

        var results = linkResults.filter { $0.source != .manifest }

        results += parseMetaTags(
            html,
            baseURL: baseURL
        )

        results += fallbackCandidates(
            baseURL: baseURL
        )

        return (deduplicated(results), manifestURL)
    }

    func candidates(
        from html: String,
        baseURL: URL
    ) -> [IconCandidate] {
        var results: [IconCandidate] = []

        results += parseLinkTags(
            html,
            baseURL: baseURL
        )

        results += parseMetaTags(
            html,
            baseURL: baseURL
        )

        results += fallbackCandidates(
            baseURL: baseURL
        )

        return deduplicated(results)
    }

    func manifestURL(
        from html: String,
        baseURL: URL
    ) -> URL? {
        parseLinkTags(
            html,
            baseURL: baseURL
        )
        .first(where: { $0.source == .manifest })?
        .url
    }

    private func parseLinkTags(
        _ html: String,
        baseURL: URL
    ) -> [IconCandidate] {
        var results: [IconCandidate] = []

        for tag in tags(
            matching: Self.linkTagRegex,
            in: html
        ) {
            let rel = attribute(
                "rel",
                in: tag
            )?.lowercased() ?? ""

            guard let href = attribute(
                "href",
                in: tag
            ),
            let url = resolvedURL(
                href,
                baseURL: baseURL
            )
            else {
                continue
            }

            if rel.contains("manifest") {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .manifest,
                        score: 250
                    )
                )
            } else if rel.contains("preload"),
                      let asValue = attribute(
                          "as",
                          in: tag
                      ),
                      asValue == "image" {

                  results.append(
                      IconCandidate(
                          url: url,
                          source: .favicon,
                          score: 150
                      )
                  )
              } else if rel.contains("apple-touch-icon") {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .appleTouchIcon,
                        score: 400,
                        declaredSize: size(
                            from: attribute("sizes", in: tag)
                        )
                    )
                )
              } else if rel.contains("fluid-icon") {
                  results.append(
                      IconCandidate(
                          url: url,
                          source: .appleTouchIcon,
                          score: 450,
                          declaredSize: size(
                              from: attribute("sizes", in: tag)
                          )
                      )
                  )
              } else if rel.contains("image_src") {
                  results.append(
                      IconCandidate(
                          url: url,
                          source: .imageSource,
                          score: 120
                      )
                  )
            } else if rel.contains("icon") {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .favicon,
                        score: 200,
                        declaredSize: size(
                            from: attribute("sizes", in: tag)
                        )
                    )
                )
            }
        }

        return results
    }

    private func parseMetaTags(
        _ html: String,
        baseURL: URL
    ) -> [IconCandidate] {
        var results: [IconCandidate] = []

        for tag in tags(
            matching: Self.metaTagRegex,
            in: html
        ) {
            let property = attribute(
                "property",
                in: tag
            )?.lowercased()

            let name = attribute(
                "name",
                in: tag
            )?.lowercased()
            
            let itemprop = attribute(
                "itemprop",
                in: tag
            )?.lowercased()

            guard let content = attribute(
                "content",
                in: tag
            ),
            let url = resolvedURL(
                content,
                baseURL: baseURL
            )
            else {
                continue
            }

            if property == "og:image" {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .openGraph,
                        score: 50
                    )
                )
            }

            if name == "twitter:image" {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .twitterCard,
                        score: 40
                    )
                )
            }
            
            if name == "msapplication-tileimage" {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .microsoftTile,
                        score: 550
                    )
                )
            }

            if itemprop == "image" {
                results.append(
                    IconCandidate(
                        url: url,
                        source: .imageSource,
                        score: 120
                    )
                )
            }
        }

        return results
    }

    private func fallbackCandidates(
        baseURL: URL
    ) -> [IconCandidate] {
        [
            "apple-touch-icon.png",
            "apple-touch-icon-precomposed.png",
            "favicon.ico"
        ]
        .compactMap {
            resolvedURL(
                $0,
                baseURL: baseURL
            )
        }
        .map {
            IconCandidate(
                url: $0,
                source: .fallback,
                score: 100
            )
        }
    }

    private func tags(
        matching regex: NSRegularExpression,
        in html: String
    ) -> [String] {
        let range = NSRange(
            html.startIndex..<html.endIndex,
            in: html
        )

        return regex.matches(
            in: html,
            options: [],
            range: range
        )
        .compactMap {
            guard let range = Range($0.range, in: html) else {
                return nil
            }
            return String(html[range])
        }
    }

    private func attribute(
        _ name: String,
        in tag: String
    ) -> String? {
        let regex = Self.attributeRegexes[name] ?? (try? NSRegularExpression(
            pattern: #"\#(name)\s*=\s*["']([^"']+)["']"#,
            options: [.caseInsensitive]
        ))

        guard let regex else {
            return nil
        }

        let range = NSRange(
            tag.startIndex..<tag.endIndex,
            in: tag
        )

        guard let match = regex.firstMatch(
            in: tag,
            options: [],
            range: range
        ),
        let valueRange = Range(
            match.range(at: 1),
            in: tag
        )
        else {
            return nil
        }

        return String(tag[valueRange])
    }

    private func resolvedURL(
        _ string: String,
        baseURL: URL
    ) -> URL? {
        guard let url = URL(
            string: string,
            relativeTo: baseURL
        )?.absoluteURL,
        let scheme = url.scheme,
        scheme == "https" || scheme == "http"
        else {
            return nil
        }

        return url
    }

    private func size(
        from value: String?
    ) -> Int? {
        guard let value else {
            return nil
        }

        return Int(
            value.split(separator: "x").first ?? ""
        )
    }

    private func deduplicated(
        _ candidates: [IconCandidate]
    ) -> [IconCandidate] {
        var seen = Set<URL>()

        return candidates
            .sorted {
                $0.score > $1.score
            }
            .filter {
                seen.insert($0.url).inserted
            }
    }
}
