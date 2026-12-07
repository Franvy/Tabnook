//
//  OnlineIconSuggestionsView.swift
//  Tabnook
//
//  Created by Laurens Karpf on 12.08.2026.
//

import SwiftUI
import AppKit

struct OnlineIconSuggestionsView: View {
    let site: Site
    let store: SiteStore
    let websiteURL: URL
    let onIconApplied: () -> Void

    private struct LoadedSuggestion: Identifiable {
        let id: URL
        let result: OnlineIconResult
        let image: NSImage
    }

    @State private var results: [LoadedSuggestion] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Suggested Online")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if results.isEmpty && isSearching {
                ProgressView()
                    .frame(
                        width: 64,
                        height: 64
                    )
            } else if hasSearched && results.isEmpty && errorMessage == nil {
                Text("No online icons found.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 72))
                ],
                spacing: 12
            ) {
                ForEach(results) { item in
                    Button {
                        store.acceptDrop(
                            data: item.result.data,
                            for: site
                        )

                        onIconApplied()
                    } label: {
                        StandardIconBox(size: 64) {
                            Image(nsImage: item.image)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .buttonStyle(.plain)
                }

                if isSearching && !results.isEmpty {
                    ProgressView()
                        .frame(
                            width: 64,
                            height: 64
                        )
                }
            }
        }
        .task(id: websiteURL) {
            await searchAutomatically()
        }
    }

    private func searchAutomatically() async {
        results = []
        isSearching = true
        hasSearched = false
        errorMessage = nil

        do {
            for try await result in OnlineIconService.shared
                .stream(
                    websiteURL: websiteURL
                ) {
                if !results.contains(
                    where: { $0.id == result.id }
                ), let image = NSImage(data: result.data) {
                    results.append(
                        LoadedSuggestion(
                            id: result.id,
                            result: result,
                            image: image
                        )
                    )
                }
            }

            isSearching = false
            hasSearched = true
        } catch is CancellationError {
            isSearching = false
        } catch {
            errorMessage = error.localizedDescription
            isSearching = false
            hasSearched = true
        }
    }
}
