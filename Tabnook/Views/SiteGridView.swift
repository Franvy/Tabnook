import SwiftUI

struct SiteGridView: View {
    private static let desiredVisualIconSpacing: CGFloat = 21
    private static let columnSpacing: CGFloat = max(
        0,
        desiredVisualIconSpacing - ((SiteGridCell.layoutWidth - SiteGridCell.iconBoxSize))
    )
    private static let rowSpacing: CGFloat = 12

    let items: [FavoriteFolderItem]
    @Binding var editingBookmarkID: FavoriteBookmark.ID?

    let onOpenFolder: (FavoriteFolder) -> Void
    let compact: Bool

    @State private var containerWidth: CGFloat = 0

    private var horizontalPadding: CGFloat {
        compact ? 16 : 28
    }

    private var interColumnSpacing: CGFloat {
        compact ? 8 : Self.columnSpacing
    }

    private var columnCount: Int {
        let innerWidth = max(SiteGridCell.layoutWidth, containerWidth - horizontalPadding * 2)
        return max(
            1,
            Int(floor((innerWidth + interColumnSpacing) / (SiteGridCell.layoutWidth + interColumnSpacing)))
        )
    }

    private var gridWidth: CGFloat {
        CGFloat(columnCount) * SiteGridCell.layoutWidth
            + CGFloat(max(0, columnCount - 1)) * interColumnSpacing
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(
                .fixed(SiteGridCell.layoutWidth),
                spacing: interColumnSpacing,
                alignment: .top
            ),
            count: columnCount
        )
    }

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView(
                "No Favorites",
                systemImage: "star",
                description: Text("Add sites to Favorites in Safari and their icons will appear here.")
            )
        } else {
            ScrollView {
                LazyVGrid(
                    columns: columns,
                    alignment: .leading,
                    spacing: compact ? 8 : Self.rowSpacing
                ) {
                    ForEach(items) { item in
                        switch item {
                        case .bookmark(let bookmark):
                            SiteGridCell(
                                bookmark: bookmark,
                                editingBookmarkID: $editingBookmarkID
                            )

                        case .folder(let folder):
                            FavoriteFolderCell(
                                folder: folder
                            ) {
                                onOpenFolder(folder)
                            }
                        }
                    }
                }
                .frame(width: gridWidth)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, compact ? 16 : 24)
                .accessibilityElement(children: .contain)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                containerWidth = newWidth
            }
            .scrollIndicators(.hidden)
        }
    }
}
