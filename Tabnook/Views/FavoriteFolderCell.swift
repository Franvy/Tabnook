//
//  FavoriteFolderCell.swift
//  Tabnook
//
//  Created by Laurens Karpf on 12.08.2026.
//

import SwiftUI

struct FavoriteFolderCell: View {
    let folder: FavoriteFolder
    let action: () -> Void
    
    @State private var hovering = false
    
    private var previewBookmarks: [FavoriteBookmark] {
        folder.items.compactMap { item in
            if case .bookmark(let bookmark) = item {
                return bookmark
            }
            
            return nil
        }
        .prefix(9)
        .map { $0 }
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                previewIcon
                
                Text(folder.title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .truncationMode(.tail)
            }
            .frame(width: SiteGridCell.iconBoxSize)
            .padding(.vertical, 10)
            .padding(.horizontal, SiteGridCell.horizontalInset)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
            .fill(.quinary)
            .opacity(hovering ? 1 : 0)
        }
        .onHover {
            hovering = $0
        }
        .animation(
            .easeOut(duration: 0.15),
            value: hovering
        )
        .help(folder.title)
    }
    
    private var previewOuterPadding: CGFloat {
        max(4, (SiteGridCell.iconBoxSize * 0.075).rounded())
    }

    private var previewGridSpacing: CGFloat { 2 }

    private var previewTileSize: CGFloat {
        floor((SiteGridCell.iconBoxSize - previewOuterPadding * 2 - previewGridSpacing * 2) / 3)
    }

    @ViewBuilder
    private var previewIcon: some View {
        if previewBookmarks.isEmpty {
            StandardIconBox(
                size: SiteGridCell.iconBoxSize,
                backgroundColor: .clear
            ) {
                Image(systemName: "folder.fill")
                    .font(.system(size: SiteGridCell.iconBoxSize * 0.55))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
        } else {
            ZStack(alignment: .center) {
                RoundedRectangle(
                    cornerRadius: IconBoxGeometry.cornerRadius(for: SiteGridCell.iconBoxSize),
                    style: .continuous
                )
                .fill(.clear)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: IconBoxGeometry.cornerRadius(for: SiteGridCell.iconBoxSize),
                        style: .continuous
                    )
                    .stroke(
                        .white.opacity(0.9),
                        lineWidth: 1
                    )
                }

                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(
                            .fixed(previewTileSize),
                            spacing: previewGridSpacing
                        ),
                        count: 3
                    ),
                    spacing: previewGridSpacing
                ) {
                    ForEach(0..<9, id: \.self) { index in
                        if index < previewBookmarks.count {
                            FolderPreviewIcon(
                                bookmark: previewBookmarks[index],
                                size: previewTileSize
                            )
                        } else {
                            Color.clear
                                .frame(
                                    width: previewTileSize,
                                    height: previewTileSize
                                )
                        }
                    }
                }
                .padding(previewOuterPadding)
            }
            .frame(
                width: SiteGridCell.iconBoxSize,
                height: SiteGridCell.iconBoxSize
            )
        }
    }
}

private struct FolderPreviewIcon: View {
    let bookmark: FavoriteBookmark
    let size: CGFloat

    @Environment(SiteStore.self) private var store
    @Environment(\.displayScale) private var displayScale

    @State private var image: CGImage?

    private var iconURL: URL {
        store.site(for: bookmark).iconURL
    }

    private var loadKey: String {
        "\(iconURL.path)#\(store.iconVersion.uuidString)"
    }

    var body: some View {
        StandardIconBox(
            size: size,
            backgroundColor: .clear
        ) {
            if let image {
                Image(
                    decorative: image,
                    scale: 1,
                    orientation: .up
                )
                .interpolation(.high)
                .resizable()
                .scaledToFill()
            } else {
                Image(systemName: "globe")
                    .font(.system(size: max(8, size * 0.45)))
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: loadKey) {
            await loadImage()
        }
    }

    private func loadImage() async {
        let url = iconURL

        guard FileManager.default.fileExists(atPath: url.path) else {
            image = nil
            return
        }

        let pixelSize = IconImageProcessor.displayMaxPixelSize(for: size, scale: displayScale)
        let thumbnail = await Task.detached(priority: .userInitiated) {
            IconImageProcessor.makeThumbnail(
                at: url,
                maxPixelSize: pixelSize
            )
        }.value

        guard !Task.isCancelled else { return }
        image = thumbnail
    }
}
