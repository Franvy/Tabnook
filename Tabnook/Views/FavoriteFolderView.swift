//
//  FavoriteFolderView.swift
//  Tabnook
//
//  Created by Laurens Karpf on 12.08.2026.
//

import SwiftUI

struct FavoriteFolderView: View {
    let initialFolder: FavoriteFolder
    let path: String
    let maximumSize: CGSize

    @Environment(SiteStore.self) private var store
    @State private var folderStack: [FolderNavigationItem] = []
    @State private var selectedBookmarkID: FavoriteBookmark.ID?

    @Environment(\.dismiss) private var dismiss

    init(
        folder: FavoriteFolder,
        path: String? = nil,
        maximumSize: CGSize
    ) {
        self.initialFolder = folder
        self.path = path ?? folder.title
        self.maximumSize = maximumSize
    }

    private var detailSheetPresented: Binding<Bool> {
        Binding(
            get: { selectedBookmarkID != nil },
            set: { newValue in
                if !newValue {
                    selectedBookmarkID = nil
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            currentFolderContent
        }
        .frame(
            minWidth: min(620, maximumSize.width),
            maxWidth: maximumSize.width,
            minHeight: min(420, maximumSize.height),
            maxHeight: maximumSize.height,
            alignment: .top
        )
        .sheet(isPresented: detailSheetPresented) {
            if let id = selectedBookmarkID, let bookmark = store.bookmark(withID: id) {
                SiteDetailView(bookmark: bookmark) {
                    selectedBookmarkID = nil
                }
                .frame(
                    minWidth: 480,
                    minHeight: 500
                )
                .environment(store)
            } else {
                ContentUnavailableView("Site Not Found", systemImage: "questionmark.app")
                    .frame(minWidth: 360, minHeight: 240)
            }
        }
        .presentationSizing(.fitted)
    }
    
    @ViewBuilder
    private func folderHeader(
        title: String,
        showsCloseButton: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if !showsCloseButton {
                Button {
                    folderStack.removeLast()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(.regularMaterial)
                        )
                }
                .buttonStyle(.plain)
            }
            if showsCloseButton {
                closeButton
            }
            
            Text(title)
                .font(.headline)
                .fontWeight(.semibold)
            
            Spacer()

            if !showsCloseButton {
                closeButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }
    
    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(.regularMaterial)
                )
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help("Close")
    }

    private var currentFolder: FavoriteFolder {
        if let top = folderStack.last {
            return store.folder(withID: top.folder.id) ?? top.folder
        }
        return store.folder(withID: initialFolder.id) ?? initialFolder
    }

    private var currentTitle: String {
        folderStack.last?.path ?? path
    }

    @ViewBuilder
    private var currentFolderContent: some View {
        VStack(spacing: 0) {
            folderHeader(
                title: currentTitle,
                showsCloseButton: folderStack.isEmpty
            )

            Divider()

            folderGrid(currentFolder)
        }
    }

    @ViewBuilder
    private func folderGrid(
        _ folder: FavoriteFolder
    ) -> some View {
        SiteGridView(
            items: folder.items,
            editingBookmarkID: $selectedBookmarkID,
            onOpenFolder: { childFolder in
                let parentPath = folderStack.last?.path ?? path

                folderStack.append(
                    FolderNavigationItem(
                        folder: childFolder,
                        path: "\(parentPath) / \(childFolder.title)"
                    )
                )
            },
            compact: true
        )
        .padding(.top, 8)
        .padding(.horizontal, 12)
        .frame(
            maxHeight: .infinity,
            alignment: .top
        )
    }
}

private struct FolderNavigationItem: Hashable {
    let folder: FavoriteFolder
    let path: String
}
