import SwiftUI
import AppKit

private enum PresentedSheet: Identifiable, Equatable {
    case detail(FavoriteBookmark.ID)
    case folder(FavoriteFolder.ID)
    case diagnostics(DiagnosticReport.ID)

    var id: String {
        switch self {
        case .detail(let bookmarkID):
            return "detail-\(bookmarkID)"
        case .folder(let folderID):
            return "folder-\(folderID)"
        case .diagnostics(let reportID):
            return "diagnostics-\(reportID.uuidString)"
        }
    }
}

enum MainWindowFramePolicy {
    static let defaultsKey = "TabnookMainWindowFrame"
    static let minSize = CGSize(width: 720, height: 520)
    static let preferredWidthRange: ClosedRange<CGFloat> = 840...1180
    static let preferredHeightRange: ClosedRange<CGFloat> = 580...820
    static let screenMargin: CGFloat = 40

    static func defaultFrame(for visibleFrame: CGRect) -> CGRect {
        let maxUsableWidth = max(minSize.width, visibleFrame.width - screenMargin * 2)
        let maxUsableHeight = max(minSize.height, visibleFrame.height - screenMargin * 2)

        let rawWidth = (visibleFrame.width * 0.62).rounded()
        let rawHeight = (visibleFrame.height * 0.68).rounded()

        let width = min(
            maxUsableWidth,
            min(preferredWidthRange.upperBound, max(preferredWidthRange.lowerBound, rawWidth))
        )
        let height = min(
            maxUsableHeight,
            min(preferredHeightRange.upperBound, max(preferredHeightRange.lowerBound, rawHeight))
        )

        let originX = (visibleFrame.midX - width / 2).rounded()
        let originY = (visibleFrame.midY - height / 2).rounded()
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    static func clampedFrame(_ savedFrame: CGRect, within screenVisibleFrames: [CGRect]) -> CGRect? {
        guard savedFrame.width >= minSize.width,
              savedFrame.height >= minSize.height,
              !screenVisibleFrames.isEmpty else {
            return nil
        }

        // Pick the screen that overlaps the saved frame most, or fall back to the first screen.
        let targetScreen = screenVisibleFrames.max { lhs, rhs in
            let lhsArea = intersectionArea(savedFrame, lhs)
            let rhsArea = intersectionArea(savedFrame, rhs)
            return lhsArea < rhsArea
        } ?? screenVisibleFrames[0]

        let width = min(max(savedFrame.width, minSize.width), targetScreen.width)
        let height = min(max(savedFrame.height, minSize.height), targetScreen.height)

        let minX = targetScreen.minX
        let maxX = max(minX, targetScreen.maxX - width)
        let minY = targetScreen.minY
        let maxY = max(minY, targetScreen.maxY - height)

        let x = min(max(savedFrame.origin.x, minX), maxX)
        let y = min(max(savedFrame.origin.y, minY), maxY)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        return intersection.width * intersection.height
    }
}

struct ContentView: View {
    @Environment(SiteStore.self) private var store
    @State private var selectedBookmarkID: FavoriteBookmark.ID?
    @State private var presentedSheet: PresentedSheet?
    @State private var isFillingMissingIcons = false
    @State private var contentSize = MainWindowFramePolicy.minSize

    var body: some View {
        content
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
            .background { MainWindowConfigurator() }
            .toolbar { mainToolbar }
            .overlay(alignment: .top) {
                if let info = store.transientInfo {
                    ToastView(message: info.message)
                        .padding(.top, 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task(id: info.id) {
                            try? await Task.sleep(for: .seconds(3))
                            if store.transientInfo?.id == info.id {
                                store.transientInfo = nil
                            }
                        }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: store.transientInfo?.id)
            .navigationTitle("Tabnook")
            .frame(
                minWidth: MainWindowFramePolicy.minSize.width,
                minHeight: MainWindowFramePolicy.minSize.height
            )
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                contentSize = newSize
            }
            .task(id: diagnosticScopeKey) {
                store.updateDiagnosticScope(bookmarks: store.favoriteBookmarks)
            }
            .onChange(of: selectedBookmarkID) { _, newID in
                if let newID {
                    presentedSheet = .detail(newID)
                } else if case .detail = presentedSheet {
                    presentedSheet = nil
                }
            }
            .onChange(of: store.diagnosticReport?.id) { _, newID in
                if let newID {
                    presentedSheet = .diagnostics(newID)
                } else if case .diagnostics = presentedSheet {
                    presentedSheet = nil
                }
            }
            .sheet(item: $presentedSheet, onDismiss: handleSheetDismiss) { sheet in
                switch sheet {
                case .detail(let bookmarkID):
                    if let bookmark = store.bookmark(withID: bookmarkID) {
                        SiteDetailView(bookmark: bookmark) {
                            presentedSheet = nil
                            selectedBookmarkID = nil
                        }
                        .frame(minWidth: 480, minHeight: 500)
                        .environment(store)
                    } else {
                        ContentUnavailableView("Site Not Found", systemImage: "questionmark.app")
                            .frame(minWidth: 360, minHeight: 240)
                    }

                case .folder(let folderID):
                    if let folder = store.folder(withID: folderID) {
                        FavoriteFolderView(
                            folder: folder,
                            maximumSize: folderSheetMaximumSize
                        )
                        .environment(store)
                    } else {
                        ContentUnavailableView("No Favorites", systemImage: "folder")
                            .frame(minWidth: 360, minHeight: 240)
                    }

                case .diagnostics:
                    if let report = store.diagnosticReport {
                        DiagnosticReportView(report: report) {
                            presentedSheet = nil
                            store.diagnosticReport = nil
                        }
                    }
                }
            }
            .alert(
                "Action Didn't Complete",
                isPresented: transientErrorBinding,
                actions: {
                    Button("OK") { store.transientError = nil }
                },
                message: {
                    Text(store.transientError?.message ?? "")
                }
            )
    }

    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        if store.state == .loaded && store.bookmarksError == nil {
            // On macOS, .primaryAction sits at the leading edge; a flexible spacer pushes the group to the trailing edge.
            ToolbarSpacer(.flexible)

            ToolbarItemGroup(placement: .automatic) {
                fillMissingIconsButton
                restartSafariButton
            }
        }
    }

    private var fillMissingIconsButton: some View {
        Button {
            fillMissingIcons()
        } label: {
            Label("Fill Missing Icons", systemImage: "wand.and.stars")
                .symbolEffect(.pulse, options: .repeating, isActive: isFillingMissingIcons)
        }
        .disabled(isFillingMissingIcons)
        .help("Fill favorites without custom icons using online suggestions")
    }

    private var restartSafariButton: some View {
        Button {
            store.restartSafari()
        } label: {
            Label("Restart Safari", systemImage: "arrow.clockwise")
                .symbolEffect(.rotate, options: .repeating, isActive: store.isRestartingSafari)
        }
        .disabled(store.isRestartingSafari)
        .help("Restart Safari to apply icon changes (⌘R)")
        .accessibilityLabel(
            store.isRestartingSafari
                ? Text("Restarting Safari")
                : Text("Restart Safari to apply changes")
        )
    }

    private var folderSheetMaximumSize: CGSize {
        CGSize(
            width: max(1, contentSize.width - 32),
            height: max(1, contentSize.height - 32)
        )
    }

    private var transientErrorBinding: Binding<Bool> {
        Binding(
            get: { store.transientError != nil },
            set: { newValue in
                if !newValue { store.transientError = nil }
            }
        )
    }

    private func handleSheetDismiss() {
        selectedBookmarkID = nil
        store.diagnosticReport = nil
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .needsPermission, .idle:
            grantView
        case .loading:
            VStack(spacing: 16) {
                ProgressView()
                    .controlSize(.large)
                Text("Reading Safari data…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Unable to read Safari database", systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.hierarchical)
            } description: {
                Text(message)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } actions: {
                Button("Re-authorize") { store.requestAccess() }
                    .buttonStyle(.borderedProminent)
            }
        case .loaded:
            if let err = store.bookmarksError {
                bookmarksErrorView(message: err)
            } else {
                SiteGridView(
                    items: store.favoriteFolderItems,
                    editingBookmarkID: $selectedBookmarkID,
                    onOpenFolder: { folder in
                        presentedSheet = .folder(folder.id)
                    },
                    compact: false
                )
            }
        }
    }

    private func fillMissingIcons() {
        guard !isFillingMissingIcons else {
            return
        }

        isFillingMissingIcons = true

        Task {
            await store.fillMissingIcons()

            await MainActor.run {
                isFillingMissingIcons = false
            }
        }
    }

    private var diagnosticScopeKey: String {
        store.favoriteBookmarks.map(\.id).joined(separator: "|")
    }

    private var grantView: some View {
        ContentUnavailableView {
            Label("Access Required", systemImage: "lock.shield.fill")
                .symbolRenderingMode(.hierarchical)
        } description: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tabnook needs to read the following to manage your favorite icons:")
                Label("Safari favorites list", systemImage: "bookmark")
                Label("Touch Icons cache", systemImage: "photo.on.rectangle")
                Label("Write and lock icon files", systemImage: "lock")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 360, alignment: .leading)
        } actions: {
            Button("Grant Access…") { store.requestAccess() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }

    private func bookmarksErrorView(message: String) -> some View {
        ContentUnavailableView {
            Label("Unable to read favorites", systemImage: "bookmark.slash.fill")
                .symbolRenderingMode(.hierarchical)
        } description: {
            Text(message)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        } actions: {
            Button("Re-authorize ~/Library/Safari/") { store.requestAccess() }
                .buttonStyle(.borderedProminent)
        }
    }
}

private struct ToastView: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(.regularMaterial)
        )
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 10, y: 3)
    }
}

private struct DiagnosticReportView: View {
    let report: DiagnosticReport
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(report.title)
                    .font(.title3)
                    .fontWeight(.semibold)
                Spacer()
                Button("Close") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            ScrollView {
                Text(report.message)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        .frame(minWidth: 520, minHeight: 320)
    }
}

private struct MainWindowConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.attach(to: nsView)
    }

    @MainActor
    final class Coordinator {
        private weak var configuredWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []
        private var isApplyingInitialFrame = false

        deinit {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func attach(to view: NSView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else { return }
                guard self.configuredWindow !== window else { return }
                self.configure(window)
            }
        }

        private func configure(_ window: NSWindow) {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers.removeAll()
            configuredWindow = window

            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
            window.titlebarSeparatorStyle = .none
            window.isRestorable = false

            applyInitialFrame(to: window)

            let center = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didMoveNotification,
                NSWindow.willCloseNotification
            ]
            for name in names {
                let token = center.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { [weak self, weak window] _ in
                    MainActor.assumeIsolated {
                        guard let self, let window, !self.isApplyingInitialFrame else { return }
                        self.persistFrame(of: window)
                    }
                }
                observers.append(token)
            }
        }

        private func applyInitialFrame(to window: NSWindow) {
            isApplyingInitialFrame = true
            defer { isApplyingInitialFrame = false }

            let screenFrames = NSScreen.screens.map(\.visibleFrame)

            if let savedString = UserDefaults.standard.string(forKey: MainWindowFramePolicy.defaultsKey) {
                let savedRect = NSRectFromString(savedString)
                if let restored = MainWindowFramePolicy.clampedFrame(savedRect, within: screenFrames) {
                    window.setFrame(restored, display: true)
                    return
                }
            }

            if let visibleFrame = (window.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                let defaultRect = MainWindowFramePolicy.defaultFrame(for: visibleFrame)
                window.setFrame(defaultRect, display: true)
            }
        }

        private func persistFrame(of window: NSWindow) {
            let frame = window.frame
            guard frame.width >= MainWindowFramePolicy.minSize.width,
                  frame.height >= MainWindowFramePolicy.minSize.height else {
                return
            }
            UserDefaults.standard.set(NSStringFromRect(frame), forKey: MainWindowFramePolicy.defaultsKey)
        }
    }
}
