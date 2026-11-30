import AppKit
import QuartzCore
import SharedCore

@MainActor
final class LauncherViewController: NSViewController, NSCollectionViewDataSource, NSSearchFieldDelegate {
    private let iconCache: ApplicationIconCaching?
    private let windowBounds: NSRect
    private let contentSafeFrame: NSRect
    private let onBlankClick: () -> Void
    private let onCreatePage: () throws -> PageRecord
    private let onReorderPage: (UUID, Int) throws -> Void
    private let onRenamePage: (UUID, String?) throws -> Void
    private let onDeletePage: (UUID) throws -> Void
    private let onMoveSlot: (UUID, UUID, Int) throws -> Void
    private let onOrganize: (OrganizationCommand) throws -> Void
    private(set) var isTrackingOrganizationMenu = false
    private var organizationPanel: OrganizationPanel?
    private var gearButton: NSButton!
    private var drawerButton: NSButton!
    private var filterButton: NSButton!
    private var tagChips: [NSButton] = []
    private var panelPress: (item: OrganizationItem, origin: NSPoint)?
    private var panelDragging = false
    private weak var highlightedFolderTarget: LauncherGridCollectionItem?
    private var folderHover = FolderHoverIntent()
    private var nextPanelPageTime: TimeInterval = 0
    private let organizationWorkspace: OrganizationWorkspaceAccess
    private let onActivateItem: (UUID) -> Void
    private let searchIndexStore: ApplicationSearchIndexStore

    private let fallbackPage = PageRecord(order: 0, createdAt: .distantPast)
    private var state: LaunchpadState
    private var selectedPageID: UUID?
    private var menuBarBackground: LauncherBackgroundView?
    private var backgroundView: LauncherBackgroundView?
    private var safeContentView: NSView?
    private var searchField: NSSearchField?
    private var collectionView: NSCollectionView?
    private var gridViewport: LauncherPageViewport?
    private var gridLayout: PagedGridCollectionViewLayout?
    private var pageControls: LauncherPageControlsView?
    private var pageSlide: PageSlide?
    private var pageOffset: CGFloat = 0
    private var neighborDirection: CGFloat = 1
    private let interactionConfiguration = LauncherInteractionConfiguration.default
    private var pointerStateMachine = LauncherPointerStateMachine()
    private var edgePageTurnGate = EdgePageTurnGate()
    private var wheelPagingGate = WheelPagingGate()
    private let pagingAlgorithm = PagingAlgorithm()
    private let keyboardNavigator = GridKeyboardNavigator()
    private let keyboardCommandResolver = LauncherKeyboardCommandResolver()
    private var longPressTimer: Timer?
    private var edgeHoverTimer: Timer?
    private var dragPreview: NSImageView?
    private var dragSourceSlotID: UUID?
    private var dragPointerInRoot: NSPoint?
    private var isEditing = false
    private var keyboardSelection: GridSelection?
    private let gridStage = NSView()
    private var parkedPages: [UUID: LauncherPageViewport] = [:]
    private var neighboringPage: LauncherPageViewport?
    private var neighboringPageID: UUID?
    private var gestureOffset: CGFloat = 0
    private var gestureVelocity: CGFloat = 0
    private var lastGestureTimestamp: TimeInterval?
    private var isPageGestureActive = false
    private var isTransitioningPage = false
    private var activePointerSource: LauncherItemLocation?
    private var activeSearchPointer: SearchResultPointer?
    private var searchCoordinator: ApplicationSearchCoordinator!
    private var searchIndexTask: Task<Void, Never>?
    private var searchResults: [ApplicationSearchResult] = []
    private var searchQuery = ""
    private var searchVisibility: SearchVisibilityScope = .ordinary
    private var searchSelectionIndex: Int?
    private var searchResultPageIndex = 0
    private var isSearchLoading = false
    private var pageIDBeforeSearch: UUID?
    private var keyboardSelectionBeforeSearch: GridSelection?

    init(
        iconCache: ApplicationIconCaching? = nil,
        state: LaunchpadState,
        selectedPageID: UUID?,
        windowBounds: NSRect,
        contentSafeFrame: NSRect,
        onBlankClick: @escaping () -> Void,
        onCreatePage: @escaping () throws -> PageRecord,
        onReorderPage: @escaping (UUID, Int) throws -> Void,
        onRenamePage: @escaping (UUID, String?) throws -> Void,
        onDeletePage: @escaping (UUID) throws -> Void,
        onMoveSlot: @escaping (UUID, UUID, Int) throws -> Void,
        onOrganize: @escaping (OrganizationCommand) throws -> Void,
        organizationWorkspace: OrganizationWorkspaceAccess? = nil,
        onActivateItem: @escaping (UUID) -> Void
    ) {
        let searchIndexStore = ApplicationSearchIndexStore()
        self.iconCache = iconCache
        self.searchIndexStore = searchIndexStore
        self.state = state
        self.selectedPageID = selectedPageID
        self.windowBounds = windowBounds
        self.contentSafeFrame = contentSafeFrame
        self.onBlankClick = onBlankClick
        self.onCreatePage = onCreatePage
        self.onReorderPage = onReorderPage
        self.onRenamePage = onRenamePage
        self.onDeletePage = onDeletePage
        self.onMoveSlot = onMoveSlot
        self.onOrganize = onOrganize
        self.organizationWorkspace = organizationWorkspace ?? OrganizationWorkspace()
        self.onActivateItem = onActivateItem
        super.init(nibName: nil, bundle: nil)
        searchCoordinator = ApplicationSearchCoordinator { query, visibility in
            try await searchIndexStore.search(query: query, visibility: visibility)
        }
        searchCoordinator.onStateChange = { [weak self] searchState in
            self?.apply(searchState: searchState)
        }
        normalizeSelection()
        rebuildSearchIndex()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        longPressTimer?.invalidate()
        edgeHoverTimer?.invalidate()
        searchIndexTask?.cancel()
    }

    override func loadView() {
        let backgroundView = LauncherBackgroundView(onBlankClick: onBlankClick)
        self.backgroundView = backgroundView
        view = backgroundView
        buildLauncherRegions(in: backgroundView)
        refreshGridAndPages()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutLauncherRegions()
    }

    func makeMenuBarContent(screenSize: NSSize, stripSize: NSSize) -> NSView {
        let clip = NSView(frame: NSRect(origin: .zero, size: stripSize))
        clip.clipsToBounds = true
        let background = LauncherBackgroundView(onBlankClick: onBlankClick)
        background.frame = NSRect(x: 0, y: stripSize.height - screenSize.height,
                                  width: screenSize.width, height: screenSize.height)
        background.applyAppearance(state.settings)
        background.setAccessibilityElement(false)
        clip.addSubview(background)
        menuBarBackground = background
        return clip
    }

    func showWallpaper(_ image: NSImage) {
        loadViewIfNeeded()
        menuBarBackground?.showWallpaper(image)
        backgroundView?.showWallpaper(image)
    }

    func showFallbackGradient() {
        loadViewIfNeeded()
        menuBarBackground?.showFallbackGradient()
        backgroundView?.showFallbackGradient()
    }

    func prepareForPresentation() {
        loadViewIfNeeded()
        view.window?.makeFirstResponder(searchField)
        menuBarBackground?.prepareForOpening(motionPolicy: motionPolicy)
        backgroundView?.prepareForOpening(motionPolicy: motionPolicy)
    }

    private func warmAdjacentIcons() {
        let neighbors = orderedPages.enumerated().filter { abs($0.offset - currentPageIndex) == 1 }.map { $0.element.id }
        let ids = Set(state.pageSlots.filter { neighbors.contains($0.pageID) }.compactMap(\.appID))
        for app in state.apps where ids.contains(app.id) { _ = iconCache?.loadIcon(for: app) { _ in } }
    }

    private var openingTask: Task<Void, Never>?

    func animateOpening() {
        menuBarBackground?.animateOpening(motionPolicy: motionPolicy)
        backgroundView?.animateOpening(motionPolicy: motionPolicy)
        let ids = Set(state.pageSlots.filter { $0.pageID == selectedPage.id }.compactMap(\.appID))
        let tasks = state.apps.filter { ids.contains($0.id) }.compactMap { iconCache?.loadIcon(for: $0) { _ in } }
        if tasks.isEmpty {
            warmAdjacentIcons()
        } else {
            openingTask = Task { [weak self] in
                for task in tasks { await task.value }
                guard !Task.isCancelled, let self else { return }
                warmAdjacentIcons()
            }
        }
    }

    func animateClosing(completion: @escaping () -> Void) {
        openingTask?.cancel()
        cancelTransientInteraction()
        menuBarBackground?.animateClosing(motionPolicy: motionPolicy, completion: {})
        backgroundView?.animateClosing(
            motionPolicy: motionPolicy,
            completion: completion
        )
    }

    func handleEscape() -> Bool {
        if panelPress != nil {
            endPanelDrag()
            return true
        }
        if organizationPanel != nil {
            closeOrganization()
            return true
        }
        if pointerStateMachine.consumesEscape {
            apply(pointerStateMachine.cancelInnermost())
            return true
        }
        if isEditing {
            setEditing(false)
            return true
        }
        if isPageGestureActive || abs(gestureOffset) > 0.5 {
            cancelPageGesture()
            return true
        }
        if isSearchActive {
            clearSearch()
            return true
        }
        return false
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        guard let command = keyboardCommandResolver.command(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) else {
            return false
        }
        if let panel = organizationPanel {
            switch command {
            case .activate:
                if let index = panel.selected ?? panel.items.keys.min(), let item = panel.items[index] { activate(item) }
            case let .move(direction):
                let indices = panel.items.keys.sorted()
                guard let first = indices.first else { return true }
                let delta: Int
                switch direction {
                case .left: delta = -1
                case .right: delta = 1
                case .up: delta = -OrganizationPanel.columns
                case .down: delta = OrganizationPanel.columns
                }
                let target = (panel.selected ?? (first - delta)) + delta
                let selected = indices.min { abs($0 - target) < abs($1 - target) } ?? first
                panel.selected = selected
                panel.page = selected / OrganizationPanel.capacity
                renderOrganization()
            }
            return true
        }
        if isSearchActive {
            switch command {
            case let .move(direction):
                moveSearchSelection(direction)
            case .activate:
                activateSearchSelection()
            }
            return true
        }
        switch command {
        case let .move(direction):
            moveKeyboardSelection(direction)
        case .activate:
            activateKeyboardSelection()
        }
        return true
    }

    func handlePointerEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown: break
        default: return false
        }
        if isTransitioningPage && activePointerSource == nil { return true }
        if let handled = organizationPointer(event) { return handled }
        if isSearchActive {
            return handleSearchPointerEvent(event)
        }
        switch event.type {
        case .leftMouseDown:
            let point = view.convert(event.locationInWindow, from: nil)
            guard let slotIndex = slotIndex(atRootPoint: point) else {
                return dismissIfGridBackground(at: point)
            }
            guard let slot = state.pageSlots.first(where: {
                      $0.pageID == selectedPage.id && $0.slotIndex == slotIndex
                  }) else {
                onBlankClick()
                return true
            }
            let source = LauncherItemLocation(
                slotID: slot.id,
                pageID: slot.pageID,
                slotIndex: slot.slotIndex
            )
            activePointerSource = source
            handlePointerEvent(.down(event), source: source)
            return true
        case .leftMouseDragged:
            guard let activePointerSource else { return false }
            handlePointerEvent(.dragged(event), source: activePointerSource)
            return true
        case .leftMouseUp:
            guard let activePointerSource else { return false }
            self.activePointerSource = nil
            handlePointerEvent(.up(event), source: activePointerSource)
            return true
        default:
            return false
        }
    }

    func apply(state: LaunchpadState) {
        guard self.state != state else { return }
        let oldState = self.state
        let oldPage = selectedPage.id
        self.state = state
        normalizeSelection()
        searchResults = []
        rebuildSearchIndex()
        guard isViewLoaded else { return }
        // Snapshot-only updates do not invalidate rendered neighboring pages.
        if oldState.settings != state.settings || oldState.pageSlots != state.pageSlots
            || oldState.folderSlots != state.folderSlots || oldState.apps != state.apps || oldState.folders != state.folders || oldState.pages != state.pages {
            for viewport in parkedPages.values { viewport.removeFromSuperview() }
            parkedPages.removeAll()
            if let grid = neighboringPage?.grid {
                (grid.collectionViewLayout as? PagedGridCollectionViewLayout)?.settings = state.settings
                grid.reloadData()
            }
        }
        if oldState.tags != state.tags { rebuildTagChips() }
        gridLayout?.settings = state.settings
        if !isSearchActive, oldState.settings == state.settings, selectedPage.id == oldPage {
            let before = oldState.pageSlots.filter { $0.pageID == oldPage }
            let after = state.pageSlots.filter { $0.pageID == oldPage }
            let previousApps = Dictionary(uniqueKeysWithValues: oldState.apps.map { ($0.id, $0) })
            let changedApps = Set(state.apps.filter { app in
                guard let old = previousApps[app.id] else { return true }
                return old.availability != app.availability || old.iconRevision != app.iconRevision
                    || old.canonicalPath != app.canonicalPath || old.localizedName != app.localizedName
                    || old.customDisplayName != app.customDisplayName
            }.map(\.id))
            let changedFolders = Set(state.folders.filter { folder in
                oldState.folders.first(where: { $0.id == folder.id }) != folder
                    || FolderIconPreview.members(of: folder.id, in: oldState) != FolderIconPreview.members(of: folder.id, in: state)
            }.map(\.id))
            let changed = (before + after).filter { slot in
                !before.contains(slot) || !after.contains(slot)
                    || slot.appID.map(changedApps.contains) == true
                    || slot.folderID.map(changedFolders.contains) == true
            }
            let indices = Set(changed.map { IndexPath(item: $0.slotIndex, section: 0) })
            if !indices.isEmpty { collectionView?.reloadItems(at: indices) }
            refreshGridAndPages(reloadGrid: false)
        } else {
            refreshGridAndPages()
        }
    }

    var currentPageID: UUID? {
        selectedPageID
    }

    private var motionPolicy: LauncherMotionPolicy {
        LauncherMotionPolicy(
            animationSpeed: state.settings.animationSpeed,
            reduceMotion: state.settings.reduceMotion
                || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
    }

    private var isSearchActive: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var gridCapacity: Int {
        state.settings.rows * state.settings.columns
    }

    private var searchResultPageCount: Int {
        max(1, Int(ceil(Double(searchResults.count) / Double(max(1, gridCapacity)))))
    }

    private var visibleSearchResults: ArraySlice<ApplicationSearchResult> {
        let start = min(searchResultPageIndex * gridCapacity, searchResults.count)
        let end = min(start + gridCapacity, searchResults.count)
        return searchResults[start..<end]
    }

    private var orderedPages: [PageRecord] {
        let pages = state.pages.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.id.uuidString < $1.id.uuidString
        }
        return pages.isEmpty ? [fallbackPage] : pages
    }

    private var selectedPage: PageRecord {
        orderedPages.first(where: { $0.id == selectedPageID }) ?? orderedPages[0]
    }

    private func normalizeSelection() {
        let pages = state.pages.sorted { $0.order < $1.order }
        guard !pages.isEmpty else {
            selectedPageID = fallbackPage.id
            return
        }
        if !pages.contains(where: { $0.id == selectedPageID }) {
            selectedPageID = pages[0].id
        }
    }

    private func buildLauncherRegions(in rootView: LauncherBackgroundView) {
        let safeContentView = NSView()
        self.safeContentView = safeContentView
        rootView.addContentSubview(safeContentView)

        let searchField = NSSearchField()
        self.searchField = searchField
        searchField.placeholderString = "搜索"
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.delegate = self
        searchField.focusRingType = .none
        searchField.controlSize = .regular
        searchField.setAccessibilityIdentifier("launcher.search-placeholder")
        searchField.setAccessibilityLabel("搜索应用")

        let gridViewport = makePageViewport()
        useViewport(gridViewport)
        gridStage.wantsLayer = true
        gridStage.clipsToBounds = true
        gridStage.addSubview(gridViewport)

        let pageControls = LauncherPageControlsView(
            onSelect: { [weak self] pageID in self?.selectPage(pageID) },
            onSelectSearchPage: { [weak self] pageIndex in
                self?.selectSearchResultPage(pageIndex)
            },
            onCreate: { [weak self] in self?.createPage() },
            onMove: { [weak self] pageID, destinationIndex in
                self?.movePage(pageID, to: destinationIndex)
            },
            onRename: { [weak self] pageID in self?.requestPageRename(pageID) },
            onDelete: { [weak self] pageID in self?.deletePage(pageID) }
        )
        self.pageControls = pageControls
        pageControls.setAccessibilityElement(true)
        pageControls.setAccessibilityRole(.group)
        pageControls.setAccessibilityIdentifier("launcher.pagination-placeholder")
        pageControls.setAccessibilityLabel("分页区")

        gearButton = ActionButton("设置") {
            NSApp.sendAction(Selector(("openSettings:")), to: NSApp.delegate, from: nil)
        }
        gearButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "设置")
        gearButton.imagePosition = .imageOnly
        gearButton.setAccessibilityIdentifier("launcher.settings")
        safeContentView.addSubview(gearButton)
        drawerButton = ActionButton("未整理") { [weak self] in self?.toggleOrganization(.drawer) }
        filterButton = ActionButton("标签 ▾") { [weak self] in self?.showFilters() }
        safeContentView.addSubview(drawerButton)
        safeContentView.addSubview(filterButton)
        rebuildTagChips()
        safeContentView.addSubview(searchField)
        safeContentView.addSubview(gridStage)
        safeContentView.addSubview(pageControls)

        layoutLauncherRegions()
    }

    private func makePageViewport(pageID: UUID? = nil) -> LauncherPageViewport {
        let layout = PagedGridCollectionViewLayout(settings: state.settings)
        let collectionView = LauncherPageGrid()
        collectionView.pageID = pageID
        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        collectionView.isSelectable = true
        collectionView.allowsEmptySelection = true
        collectionView.wantsLayer = true
        collectionView.backgroundColors = [.clear]
        collectionView.autoresizingMask = [.width, .height]
        collectionView.register(
            LauncherGridCollectionItem.self,
            forItemWithIdentifier: LauncherGridCollectionItem.identifier
        )
        collectionView.setAccessibilityElement(true)
        collectionView.setAccessibilityRole(.group)
        collectionView.setAccessibilityIdentifier("launcher.grid-placeholder")
        collectionView.setAccessibilityLabel("应用网格")

        let gridViewport = LauncherPageViewport(grid: collectionView)
        gridViewport.setAccessibilityElement(true)
        gridViewport.setAccessibilityRole(.group)
        gridViewport.setAccessibilityIdentifier("launcher.grid.viewport")
        collectionView.onScrollWheel = { [weak self] in self?.handleScrollWheel($0) }

        gridViewport.wantsLayer = true
        return gridViewport
    }

    private func useViewport(_ viewport: LauncherPageViewport) {
        gridViewport = viewport
        collectionView = viewport.grid
        gridLayout = collectionView?.collectionViewLayout as? PagedGridCollectionViewLayout
    }

    private func layoutLauncherRegions() {
        guard let safeContentView,
              let searchField,
              let gridViewport,
              let pageControls
        else { return }
        let rootBounds = windowBounds
        let safeFrame = contentSafeFrame.intersection(rootBounds)
        let effectiveSafeFrame = safeFrame.isNull ? rootBounds : safeFrame
        let horizontalMargin = min(44.0, max(20.0, effectiveSafeFrame.width * 0.035))
        let topMargin = min(14.0, max(8.0, effectiveSafeFrame.height * 0.015))
        let bottomMargin = min(34.0, max(18.0, effectiveSafeFrame.height * 0.035))
        let contentFrame = NSRect(
            x: effectiveSafeFrame.minX + horizontalMargin,
            y: effectiveSafeFrame.minY + bottomMargin,
            width: max(0, effectiveSafeFrame.width - 2 * horizontalMargin),
            height: max(0, effectiveSafeFrame.height - topMargin - bottomMargin)
        )
        safeContentView.frame = contentFrame

        let searchWidth = min(260, max(160, contentFrame.width * 0.22), max(0, contentFrame.width - 2 * 156))
        searchField.frame = NSRect(
            x: (contentFrame.width - searchWidth) / 2,
            y: max(0, contentFrame.height - 28),
            width: searchWidth,
            height: 28
        )
        pageControls.frame = NSRect(x: 0, y: 0, width: contentFrame.width, height: 42)

        gearButton.frame = NSRect(x: contentFrame.width - 34, y: searchField.frame.midY - 14, width: 34, height: 28)
        drawerButton.frame = NSRect(x: searchField.frame.maxX + 6, y: searchField.frame.midY - 14, width: 112, height: 28)
        layoutTags(below: searchField, width: contentFrame.width)
        let safeMidY = effectiveSafeFrame.midY - contentFrame.minY
        let availableAbove = filterButton.frame.minY - 4 - safeMidY
        let availableBelow = safeMidY - (pageControls.frame.maxY + 12)
        let halfGridHeight = max(0, min(availableAbove, availableBelow))
        gridStage.frame = NSRect(
            x: 0,
            y: safeMidY - halfGridHeight,
            width: contentFrame.width,
            height: 2 * halfGridHeight
        )
        gridViewport.frame = gridStage.bounds.offsetBy(dx: pageOffset, dy: 0)
        gridViewport.layoutSubtreeIfNeeded()
    }

    private func refreshGridAndPages(reloadGrid: Bool = true) {
        gearButton?.isHidden = !state.settings.showsSettingsGear
        menuBarBackground?.applyAppearance(state.settings)
        backgroundView?.applyAppearance(state.settings)
        let count = state.unorganizedApps.count
        drawerButton?.title = "未整理 (\(count))"
        drawerButton?.isHidden = count == 0
        drawerButton?.isEnabled = count > 0
        renderOrganization()
        if reloadGrid {
            collectionView?.reloadData()
            gridLayout?.invalidateLayout()
        }
        if isSearchActive {
            pageControls?.updateSearch(
                pageCount: searchResultPageCount,
                selectedPageIndex: searchResultPageIndex,
                resultCount: searchResults.count,
                isLoading: isSearchLoading
            )
            DispatchQueue.main.async { [weak self] in
                self?.applyVisibleInteractionState()
            }
            return
        }
        let slotCounts = Dictionary(grouping: state.pageSlots, by: \PageSlot.pageID)
            .mapValues(\.count)
        pageControls?.update(
            pages: orderedPages,
            selectedPageID: selectedPage.id,
            slotCounts: slotCounts,
            showsPageNames: state.settings.showsPageNames
        )
        DispatchQueue.main.async { [weak self] in
            self?.applyVisibleInteractionState()
        }
    }

    private func selectPage(_ pageID: UUID) {
        guard let destinationIndex = orderedPages.firstIndex(where: { $0.id == pageID }) else {
            return
        }
        transitionToPage(at: destinationIndex)
    }

    private func selectSearchResultPage(_ pageIndex: Int) {
        guard isSearchActive, (0..<searchResultPageCount).contains(pageIndex) else { return }
        searchResultPageIndex = pageIndex
        refreshGridAndPages()
    }

    private func createPage() {
        do {
            let page = try onCreatePage()
            selectedPageID = page.id
            refreshGridAndPages()
        } catch {
            present(error: error)
        }
    }

    private func movePage(_ pageID: UUID, to destinationIndex: Int) {
        do {
            try onReorderPage(pageID, destinationIndex)
        } catch {
            present(error: error)
        }
    }

    private func requestPageRename(_ pageID: UUID) {
        guard let page = orderedPages.first(where: { $0.id == pageID }) else { return }
        let alert = NSAlert()
        alert.messageText = "命名页面"
        alert.informativeText = "页面名称默认不会显示；可在布局设置中统一显示。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(string: page.name ?? "")
        field.placeholderString = "页面名称"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field

        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try self?.onRenamePage(pageID, field.stringValue)
            } catch {
                self?.present(error: error)
            }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    private func deletePage(_ pageID: UUID) {
        do {
            let pagesBeforeDeletion = orderedPages
            let deletedIndex = pagesBeforeDeletion.firstIndex(where: { $0.id == pageID }) ?? 0
            try onDeletePage(pageID)
            let remainingPages = orderedPages
            selectedPageID = remainingPages[min(deletedIndex, remainingPages.count - 1)].id
            refreshGridAndPages()
        } catch {
            present(error: error)
        }
    }

    private func present(error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "无法更新布局"
        alert.informativeText = layoutErrorDescription(error)
        alert.addButton(withTitle: "好")
        if let window = view.window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func layoutErrorDescription(_ error: Error) -> String {
        if let error = error as? OrganizationError { return error.localizedDescription }
        switch error {
        case GridLayoutError.pageIsNotEmpty:
            return "只能删除空白页面。"
        case GridLayoutError.cannotDeleteOnlyPage:
            return "至少需要保留一个页面。"
        case LaunchpadValidationError.invalidSettings:
            return "该网格配置不合法，原布局没有改变。"
        default:
            return "更改未保存，原布局保持不变。"
        }
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(
        _ collectionView: NSCollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        isSearchActive ? visibleSearchResults.count : gridCapacity
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(
            withIdentifier: LauncherGridCollectionItem.identifier,
            for: indexPath
        )
        guard let gridItem = item as? LauncherGridCollectionItem else { return item }
        if isSearchActive {
            let visibleResults = Array(visibleSearchResults)
            guard visibleResults.indices.contains(indexPath.item),
                  let app = state.apps.first(where: {
                      $0.id == visibleResults[indexPath.item].appID
                  }) else { return gridItem }
            let globalResultIndex = searchResultPageIndex * gridCapacity + indexPath.item
            let scale = gridLayout?.presentationMetrics?.scale ?? 1
            gridItem.configure(
                iconCache: iconCache,
                slotIndex: indexPath.item,
                accessibilityIdentifier: "launcher.search.result.\(app.id.uuidString)",
                app: app,
                folder: nil,
                showsLabel: state.settings.showsLabels,
                labelColor: Self.color(state.settings.labelColor),
                labelFontSize: max(7, state.settings.labelFontSize * scale),
                isDraggable: false
            )
            gridItem.setEditing(false, motionPolicy: motionPolicy)
            gridItem.setKeyboardSelected(searchSelectionIndex == globalResultIndex)
            return gridItem
        }
        let pageID = collectionView === self.collectionView ? selectedPage.id : (collectionView as? LauncherPageGrid)?.pageID ?? selectedPage.id
        configure(gridItem, pageID: pageID, indexPath: indexPath)
        return gridItem
    }

    private func configure(_ gridItem: LauncherGridCollectionItem, pageID: UUID, indexPath: IndexPath) {
        let slot = state.pageSlots.first {
            $0.pageID == pageID && $0.slotIndex == indexPath.item
        }
        let app = slot?.appID.flatMap { appID in
            state.apps.first(where: { $0.id == appID })
        }
        let folder = slot?.folderID.flatMap { folderID in
            state.folders.first(where: { $0.id == folderID })
        }
        let scale = gridLayout?.presentationMetrics?.scale ?? 1
        gridItem.configure(
            iconCache: iconCache,
            slotIndex: indexPath.item,
            accessibilityIdentifier: "launcher.grid.slot.\(indexPath.item)",
            app: app,
            folder: folder,
            folderMembers: folder.map { FolderIconPreview.members(of: $0.id, in: state) } ?? [],
            showsLabel: state.settings.showsLabels,
            labelColor: Self.color(state.settings.labelColor),
            labelFontSize: max(7, state.settings.labelFontSize * scale),
            isDraggable: slot != nil
        )
        gridItem.setEditing(isEditing, motionPolicy: motionPolicy)
        gridItem.setKeyboardSelected(
            pageID == selectedPage.id && keyboardSelection?.pageIndex == currentPageIndex
                && keyboardSelection?.slotIndex == indexPath.item
        )
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let searchField = notification.object as? NSSearchField else { return }
        updateSearchQuery(searchField.stringValue)
    }

    private func updateSearchQuery(_ query: String) {
        closeOrganization()
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery == "已隐藏", let tag = state.tags.first(where: { $0.kind == .hiddenSystem }) {
            clearSearch()
            openOrganization(.tag(tag.id))
            return
        }
        if trimmedQuery.isEmpty {
            clearSearch()
            return
        }
        if !isSearchActive {
            pageIDBeforeSearch = selectedPageID
            keyboardSelectionBeforeSearch = keyboardSelection
            cancelTransientInteraction()
        }
        searchQuery = query
        searchSelectionIndex = nil
        searchResultPageIndex = 0
        searchResults = []
        searchCoordinator.submit(query: query, visibility: searchVisibility)
    }

    private func clearSearch() {
        searchField?.stringValue = ""
        searchQuery = ""
        searchResults = []
        isSearchLoading = false
        searchSelectionIndex = nil
        searchResultPageIndex = 0
        if let pageIDBeforeSearch,
           orderedPages.contains(where: { $0.id == pageIDBeforeSearch }) {
            selectedPageID = pageIDBeforeSearch
        }
        keyboardSelection = keyboardSelectionBeforeSearch
        pageIDBeforeSearch = nil
        keyboardSelectionBeforeSearch = nil
        activeSearchPointer = nil
        searchCoordinator.cancel()
        refreshGridAndPages()
    }

    private func apply(searchState: ApplicationSearchState) {
        guard searchState.query == searchQuery, isSearchActive else { return }
        let previouslySelectedAppID = searchSelectionIndex.flatMap { index in
            searchResults.indices.contains(index) ? searchResults[index].appID : nil
        }
        searchResults = searchState.results
        isSearchLoading = searchState.isSearching
        if let previouslySelectedAppID,
           let newIndex = searchResults.firstIndex(where: { $0.appID == previouslySelectedAppID }) {
            searchSelectionIndex = newIndex
            searchResultPageIndex = newIndex / max(1, gridCapacity)
        } else {
            searchSelectionIndex = nil
            searchResultPageIndex = min(searchResultPageIndex, searchResultPageCount - 1)
        }
        refreshGridAndPages()
    }

    private func rebuildSearchIndex() {
        searchIndexTask?.cancel()
        let stateSnapshot = state
        searchIndexTask = Task { [weak self] in
            guard let self else { return }
            do {
                let replaced = try await self.searchIndexStore.replaceState(stateSnapshot)
                guard replaced, !Task.isCancelled else { return }
                if self.isSearchActive {
                    self.searchCoordinator.refresh()
                }
            } catch is CancellationError {
                return
            } catch {
                AppLog.errors.error("Search index rebuild failed")
            }
        }
    }

    private func handleSearchPointerEvent(_ event: NSEvent) -> Bool {
        let point = view.convert(event.locationInWindow, from: nil)
        switch event.type {
        case .leftMouseDown:
            guard let (visibleIndex, result) = searchResult(atRootPoint: point) else {
                return dismissIfGridBackground(at: point)
            }
            let globalIndex = searchResultPageIndex * gridCapacity + visibleIndex
            searchSelectionIndex = globalIndex
            activeSearchPointer = SearchResultPointer(appID: result.appID, origin: point)
            applyVisibleInteractionState()
            return true
        case .leftMouseDragged:
            guard let activeSearchPointer else { return false }
            let distance = hypot(
                point.x - activeSearchPointer.origin.x,
                point.y - activeSearchPointer.origin.y
            )
            if distance >= interactionConfiguration.dragMovementThreshold {
                self.activeSearchPointer = nil
            }
            return true
        case .leftMouseUp:
            guard let pointer = activeSearchPointer else { return false }
            activeSearchPointer = nil
            guard let (visibleIndex, result) = searchResult(atRootPoint: point),
                  result.appID == pointer.appID else { return true }
            pulse(slotIndex: visibleIndex)
            onActivateItem(result.appID)
            return true
        default:
            return false
        }
    }

    private func searchResult(
        atRootPoint point: NSPoint
    ) -> (visibleIndex: Int, result: ApplicationSearchResult)? {
        guard let visibleIndex = slotIndex(atRootPoint: point) else { return nil }
        let results = Array(visibleSearchResults)
        guard results.indices.contains(visibleIndex) else { return nil }
        return (visibleIndex, results[visibleIndex])
    }

    private func moveSearchSelection(_ direction: GridNavigationDirection) {
        guard !searchResults.isEmpty else { return }
        let current = searchSelectionIndex ?? 0
        let destination: Int
        switch direction {
        case .left:
            destination = max(0, current - 1)
        case .right:
            destination = min(searchResults.count - 1, current + 1)
        case .up:
            destination = max(0, current - state.settings.columns)
        case .down:
            destination = min(searchResults.count - 1, current + state.settings.columns)
        }
        searchSelectionIndex = destination
        searchResultPageIndex = destination / max(1, gridCapacity)
        refreshGridAndPages()
        let visibleIndex = destination % max(1, gridCapacity)
        if let item = collectionView?.item(
            at: IndexPath(item: visibleIndex, section: 0)
        ) as? LauncherGridCollectionItem {
            NSAccessibility.post(
                element: item.view,
                notification: .focusedUIElementChanged
            )
        }
    }

    private func activateSearchSelection() {
        guard let result = searchResults[safe: searchSelectionIndex ?? 0] else { return }
        let resultIndex = searchSelectionIndex ?? 0
        searchSelectionIndex = resultIndex
        searchResultPageIndex = resultIndex / max(1, gridCapacity)
        refreshGridAndPages()
        pulse(slotIndex: resultIndex % max(1, gridCapacity))
        onActivateItem(result.appID)
    }
}

private struct SearchResultPointer {
    let appID: UUID
    let origin: NSPoint
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private enum LauncherItemPointerEvent {
    case down(NSEvent)
    case dragged(NSEvent)
    case up(NSEvent)
}

@MainActor
private extension LauncherViewController {
    var currentPageIndex: Int {
        orderedPages.firstIndex(where: { $0.id == selectedPage.id }) ?? 0
    }

    func handlePointerEvent(
        _ pointerEvent: LauncherItemPointerEvent,
        source: LauncherItemLocation
    ) {
        switch pointerEvent {
        case let .down(event):
            let point = view.convert(event.locationInWindow, from: nil)
            keyboardSelection = GridSelection(
                pageIndex: currentPageIndex,
                slotIndex: source.slotIndex
            )
            applyVisibleInteractionState()
            if isEditing {
                apply(pointerStateMachine.beginDragFromEditing(source: source, point: point))
            } else {
                apply(pointerStateMachine.pointerDown(
                    source: source,
                    point: point,
                    time: event.timestamp
                ))
                scheduleLongPress()
            }
        case let .dragged(event):
            longPressTimer?.invalidate()
            longPressTimer = nil
            let point = view.convert(event.locationInWindow, from: nil)
            if pointerStateMachine.state == .editing {
                apply(pointerStateMachine.beginDragFromEditing(source: source, point: point))
            } else {
                apply(pointerStateMachine.pointerMoved(to: point, time: event.timestamp))
            }
        case let .up(event):
            longPressTimer?.invalidate()
            longPressTimer = nil
            let point = view.convert(event.locationInWindow, from: nil)
            apply(pointerStateMachine.pointerUp(at: point))
        }
    }

    func scheduleLongPress() {
        longPressTimer?.invalidate()
        let timer = Timer(
            timeInterval: interactionConfiguration.longPressDuration,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.apply(
                    self.pointerStateMachine.longPressFired(
                        at: ProcessInfo.processInfo.systemUptime
                    )
                )
            }
        }
        longPressTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func apply(_ effects: [LauncherPointerEffect]) {
        for effect in effects {
            switch effect {
            case let .activate(slotID):
                guard let slot = state.pageSlots.first(where: { $0.id == slotID }) else {
                    continue
                }
                pulse(slotIndex: slot.slotIndex)
                if let appID = slot.appID {
                    onActivateItem(appID)
                } else if let id = slot.folderID { openOrganization(.folder(id)) }
            case .enterEditing:
                setEditing(true)
            case let .beginDrag(source, pointer):
                setEditing(true)
                pageControls?.setInteractionStatus("拖动中")
                beginDrag(source: source, pointer: pointer)
            case let .updateDrag(pointer):
                updateDrag(pointer: pointer)
            case let .proposeDrop(source, pointer):
                commitDrop(source: source, pointer: pointer)
            case .cancelDrag, .restoreSource:
                cleanUpDragPreview()
            case .exitEditing:
                setEditing(false)
            }
        }
    }

    func setEditing(_ editing: Bool) {
        isEditing = editing
        applyVisibleInteractionState()
        pageControls?.setEditing(editing)
    }

    func beginDrag(source: LauncherItemLocation, pointer: NSPoint) {
        dragSourceSlotID = source.slotID
        dragPointerInRoot = pointer
        if let sourceItem = collectionView?.item(
            at: IndexPath(item: source.slotIndex, section: 0)
        ) as? LauncherGridCollectionItem {
            sourceItem.view.alphaValue = 0.18
            if let representation = sourceItem.view.bitmapImageRepForCachingDisplay(
                in: sourceItem.view.bounds
            ) {
                sourceItem.view.cacheDisplay(in: sourceItem.view.bounds, to: representation)
                let image = NSImage(size: sourceItem.view.bounds.size)
                image.addRepresentation(representation)
                let preview = NSImageView()
                preview.image = image
                preview.imageScaling = .scaleProportionallyUpOrDown
                preview.wantsLayer = true
                preview.layer?.shadowColor = NSColor.black.cgColor
                preview.layer?.shadowOpacity = 0.35
                preview.layer?.shadowRadius = 12
                preview.frame.size = sourceItem.view.bounds.size
                view.addSubview(preview, positioned: .above, relativeTo: nil)
                dragPreview = preview
            }
        }
        updateDrag(pointer: pointer)
        startEdgeHoverTimer()
    }

    func updateDrag(pointer: NSPoint) {
        dragPointerInRoot = pointer
        trackFolderHover(pointer)
        guard let dragPreview else { return }
        dragPreview.frame.origin = NSPoint(
            x: pointer.x - dragPreview.frame.width / 2,
            y: pointer.y - dragPreview.frame.height / 2
        )
    }

    func commitDrop(source: LauncherItemLocation, pointer: NSPoint) {
        let toDrawer = drawerButton.isEnabled && drawerButton.bounds.contains(drawerButton.convert(pointer, from: view))
        guard let destinationSlotIndex = slotIndex(atRootPoint: pointer) ?? (toDrawer ? source.slotIndex : nil) else {
            apply(pointerStateMachine.commitFailed())
            return
        }
        do {
            guard let origin = state.pageSlots.first(where: { $0.id == source.slotID }) else { throw OrganizationError.stale }
            let target = pageSlot(at: pointer)
            if let app = origin.appID, toDrawer { try onOrganize(.unorganize(app)) }
            else if let app = origin.appID, let folder = target?.folderID { try onOrganize(.intoFolder(app, folder, index: nil)) }
            else if let app = origin.appID, let other = target?.appID, folderReady(other, at: pointer) {
                try onOrganize(.group(app, over: other))
            } else if toDrawer || (origin.folderID != nil && target?.folderID != nil && target?.id != origin.id) {
                throw OrganizationError.occupied
            } else {
                try onMoveSlot(source.slotID, selectedPage.id, destinationSlotIndex)
            }
            _ = pointerStateMachine.commitSucceeded()
            keyboardSelection = GridSelection(
                pageIndex: currentPageIndex,
                slotIndex: destinationSlotIndex
            )
            cleanUpDragPreview()
            pageControls?.setInteractionStatus("已移动")
        } catch {
            apply(pointerStateMachine.commitFailed())
            pageControls?.setInteractionStatus("移动已取消")
            present(error: error)
        }
    }

    func dismissIfGridBackground(at point: NSPoint) -> Bool {
        guard let viewport = gridViewport, viewport.bounds.contains(viewport.convert(point, from: view)) else { return false }
        onBlankClick()
        return true
    }

    func slotIndex(atRootPoint point: NSPoint) -> Int? {
        guard let collectionView,
              let layout = gridLayout else { return nil }
        let collectionPoint = collectionView.convert(point, from: view)
        let capacity = state.settings.rows * state.settings.columns
        for slotIndex in 0..<capacity {
            let indexPath = IndexPath(item: slotIndex, section: 0)
            if layout.layoutAttributesForItem(at: indexPath)?.frame.contains(collectionPoint) == true {
                return slotIndex
            }
        }
        return nil
    }

    func cleanUpDragPreview() {
        if let source = state.pageSlots.first(where: { $0.id == dragSourceSlotID && $0.pageID == selectedPage.id }),
           let item = collectionView?.item(at: IndexPath(item: source.slotIndex, section: 0)) {
            item.view.alphaValue = 1
        }
        dragPreview?.removeFromSuperview()
        dragPreview = nil
        dragSourceSlotID = nil
        highlightedFolderTarget?.setFolderIntent(nil)
        highlightedFolderTarget = nil
        folderHover = FolderHoverIntent()
        dragPointerInRoot = nil
        edgeHoverTimer?.invalidate()
        edgeHoverTimer = nil
        edgePageTurnGate.reset()
        applyVisibleInteractionState()
    }

    func startEdgeHoverTimer() {
        edgeHoverTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.advanceEdgeHover() }
        }
        edgeHoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func advanceEdgeHover() {
        guard let point = dragPointerInRoot,
              !isTransitioningPage else { return }
        trackFolderHover(point)
        if let panel = organizationPanel, panelDragging {
            let local = panel.convert(point, from: view)
            if let direction = panel.pageButtons.first(where: { $0.value.isEnabled && $0.value.frame.contains(local) })?.key,
               ProcessInfo.processInfo.systemUptime >= nextPanelPageTime {
                panel.onPage?(direction)
                nextPanelPageTime = ProcessInfo.processInfo.systemUptime + 0.6
            }
        }
        let pageIndex = currentPageIndex
        guard let direction = edgePageTurnGate.update(
            pointerX: point.x,
            viewportWidth: view.bounds.width,
            time: ProcessInfo.processInfo.systemUptime,
            canMovePrevious: pageIndex > 0,
            canMoveNext: pageIndex < orderedPages.count - 1
        ) else { return }
        transitionToPage(at: pageIndex + direction.rawValue)
    }

    func applyVisibleInteractionState() {
        guard let collectionView else { return }
        for item in collectionView.visibleItems() {
            guard let item = item as? LauncherGridCollectionItem,
                  let indexPath = collectionView.indexPath(for: item) else { continue }
            if isSearchActive {
                let globalIndex = searchResultPageIndex * gridCapacity + indexPath.item
                item.setEditing(false, motionPolicy: motionPolicy)
                item.setKeyboardSelected(searchSelectionIndex == globalIndex)
                continue
            }
            item.setEditing(isEditing, motionPolicy: motionPolicy)
            item.setKeyboardSelected(
                keyboardSelection?.pageIndex == currentPageIndex
                    && keyboardSelection?.slotIndex == indexPath.item
            )
            if state.pageSlots.contains(where: {
                $0.id == dragSourceSlotID
                    && $0.pageID == selectedPage.id
                    && $0.slotIndex == indexPath.item
            }) {
                item.view.alphaValue = 0.18
            }
        }
    }

    func cancelTransientInteraction() {
        longPressTimer?.invalidate()
        longPressTimer = nil
        activePointerSource = nil
        while pointerStateMachine.consumesEscape {
            apply(pointerStateMachine.cancelInnermost())
        }
        cleanUpDragPreview()
        setEditing(false)
        cancelPageGesture()
    }

    func handleScrollWheel(_ event: NSEvent) {
        guard !isSearchActive,
              !isTransitioningPage,
              dragPreview == nil,
              event.momentumPhase.isEmpty,
              orderedPages.count > 1 else { return }
        let delta = primaryPagingDelta(for: event)
        if event.phase.contains(.cancelled) { cancelPageGesture(); return }
        if abs(delta) <= 0.01 {
            if isPageGestureActive && event.phase.contains(.ended) { completePageGesture() }
            return
        }

        if event.phase.contains(.began) {
            pageSlide?.stop()
            pageSlide = nil
            isPageGestureActive = true
            gestureOffset = pageOffset
            gestureVelocity = 0
            lastGestureTimestamp = event.timestamp
        }

        if isPageGestureActive || !event.phase.isEmpty {
            let previousTimestamp = lastGestureTimestamp ?? event.timestamp
            let elapsed = max(1.0 / 240.0, event.timestamp - previousTimestamp)
            gestureVelocity = delta / elapsed
            lastGestureTimestamp = event.timestamp
            gestureOffset += delta
            let width = max(1, gridStage.bounds.width)
            gestureOffset = max(-width * 0.88, min(width * 0.88, gestureOffset))
            if motionPolicy.usesSpatialMotion {
                prepareNeighbor(at: currentPageIndex + (gestureOffset < 0 ? 1 : -1))
                setCollectionOffset(gestureOffset)
            } else {
                pageControls?.setPagingFeedback(progress: min(1, abs(gestureOffset) / width))
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                completePageGesture()
            }
            return
        }

        if let destination = wheelPagingGate.update(
            delta: delta,
            time: event.timestamp,
            currentIndex: currentPageIndex,
            pageCount: orderedPages.count
        ) {
            transitionToPage(at: destination)
        }
    }

    func primaryPagingDelta(for event: NSEvent) -> CGFloat {
        abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX
            : event.scrollingDeltaY
    }

    func completePageGesture() {
        let width = max(1, gridStage.bounds.width)
        let decision = pagingAlgorithm.decision(
            currentIndex: currentPageIndex,
            pageCount: orderedPages.count,
            pageWidth: width,
            offset: gestureOffset,
            velocity: gestureVelocity
        )
        isPageGestureActive = false
        lastGestureTimestamp = nil
        pageControls?.setPagingFeedback(progress: 0)
        switch decision {
        case .stay:
            animateCollectionOffset(to: 0, duration: motionPolicy.duration(for: 0.22))
        case let .change(index):
            transitionToPage(at: index)
        }
        gestureOffset = 0
        gestureVelocity = 0
    }

    func cancelPageGesture() {
        guard !isTransitioningPage else { return }
        isPageGestureActive = false
        gestureOffset = 0
        gestureVelocity = 0
        lastGestureTimestamp = nil
        pageControls?.setPagingFeedback(progress: 0)
        animateCollectionOffset(to: 0, duration: motionPolicy.duration(for: 0.18))
    }

    func transitionToPage(at destinationIndex: Int, completion: (() -> Void)? = nil) {
        guard orderedPages.indices.contains(destinationIndex) else {
            animateCollectionOffset(to: 0, duration: motionPolicy.duration(for: 0.16))
            completion?()
            return
        }
        let sourceIndex = currentPageIndex
        guard destinationIndex != sourceIndex else {
            animateCollectionOffset(to: 0, duration: motionPolicy.duration(for: 0.16))
            completion?()
            return
        }
        guard !isTransitioningPage else { return }
        isTransitioningPage = true
        let destinationPageID = orderedPages[destinationIndex].id

        let width = max(1, gridStage.bounds.width)
        let outgoingTarget = destinationIndex > sourceIndex ? -width : width
        prepareNeighbor(at: destinationIndex)
        let finish = { [weak self] in
            guard let self, let next = self.neighboringPage,
                  let old = self.gridViewport else { return }
            guard self.orderedPages.contains(where: { $0.id == destinationPageID }), !self.isSearchActive else {
                self.setCollectionOffset(0)
                self.removeNeighbor()
                self.isTransitioningPage = false
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            old.isHidden = true
            old.grid.pageID = self.selectedPage.id
            self.parkedPages[self.selectedPage.id] = old
            self.selectedPageID = destinationPageID
            self.neighboringPage = nil
            self.neighboringPageID = nil
            self.pageOffset = 0
            next.setFrameOrigin(.zero)
            next.identifier = nil
            self.useViewport(next)
            self.pageControls?.select(destinationPageID, showsPageNames: self.state.settings.showsPageNames)
            self.applyVisibleInteractionState()
            self.trimParkedPages()
            CATransaction.commit()
            self.warmAdjacentIcons()
            self.isTransitioningPage = false
            completion?()
        }
        if motionPolicy.usesSpatialMotion {
            animateCollectionOffset(to: outgoingTarget, duration: motionPolicy.duration(for: 0.30), completion: finish)
        } else {
            setCollectionOffset(outgoingTarget)
            finish()
        }
    }

    func trimParkedPages() {
        let adjacent = Set(orderedPages.enumerated().filter { abs($0.offset - currentPageIndex) == 1 }.map { $0.element.id })
        for key in parkedPages.keys.filter({ !adjacent.contains($0) }) {
            parkedPages.removeValue(forKey: key)?.removeFromSuperview()
        }
    }

    func removeNeighbor() {
        if let page = neighboringPage, let id = neighboringPageID {
            page.isHidden = true
            parkedPages[id] = page
        }
        neighboringPage = nil
        neighboringPageID = nil
        trimParkedPages()
    }

    func prepareNeighbor(at index: Int) {
        guard orderedPages.indices.contains(index), gridViewport != nil else { removeNeighbor(); return }
        let page = orderedPages[index]
        if neighboringPageID == page.id { return }
        removeNeighbor()
        let next = parkedPages.removeValue(forKey: page.id) ?? makePageViewport(pageID: page.id)
        next.identifier = NSUserInterfaceItemIdentifier("launcher.paging.neighbor")
        next.isHidden = false
        neighborDirection = index > currentPageIndex ? 1 : -1
        next.frame = gridStage.bounds.offsetBy(dx: neighborDirection * gridStage.bounds.width + pageOffset, dy: 0)
        if next.superview == nil { gridStage.addSubview(next) }
        next.layoutSubtreeIfNeeded()
        next.grid.layoutSubtreeIfNeeded()
        neighboringPage = next
        neighboringPageID = page.id
    }

    func setCollectionOffset(_ offset: CGFloat) {
        let scale = view.window?.backingScaleFactor ?? 1
        pageOffset = (offset * scale).rounded() / scale
        gridViewport?.setFrameOrigin(NSPoint(x: pageOffset, y: 0))
        neighboringPage?.setFrameOrigin(NSPoint(x: neighborDirection * gridStage.bounds.width + pageOffset, y: 0))
    }

    func animateCollectionOffset(to offset: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        pageSlide?.stop()
        pageSlide = nil
        let start = pageOffset
        let finish = { [weak self] in
            if offset == 0 { self?.removeNeighbor() }
            completion?()
        }
        guard duration > 0, abs(start - offset) > 0.1 else {
            setCollectionOffset(offset)
            finish()
            return
        }
        let slide = PageSlide(duration: duration, animationCurve: .easeOut)
        slide.animationBlockingMode = .nonblocking
        slide.frameRate = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
        slide.update = { [weak self, weak slide] progress, ended in
            guard let self, self.pageSlide === slide else { return }
            setCollectionOffset(ended ? offset : start + (offset - start) * progress)
            if ended {
                pageSlide = nil
                finish()
            }
        }
        pageSlide = slide
        slide.start()
    }

    func moveKeyboardSelection(_ direction: GridNavigationDirection) {
        guard dragPreview == nil else { return }
        let occupiedSlots = orderedPages.map { page in
            state.pageSlots
                .filter { $0.pageID == page.id }
                .map(\.slotIndex)
        }
        guard let destination = keyboardNavigator.movedSelection(
            from: keyboardSelection,
            direction: direction,
            occupiedSlotsByPage: occupiedSlots,
            columns: state.settings.columns
        ) else { return }

        let applySelection = { [weak self] in
            guard let self else { return }
            self.keyboardSelection = destination
            self.applyVisibleInteractionState()
            if let item = self.collectionView?.item(
                at: IndexPath(item: destination.slotIndex, section: 0)
            ) as? LauncherGridCollectionItem {
                NSAccessibility.post(
                    element: item.view,
                    notification: .focusedUIElementChanged
                )
            }
        }
        if destination.pageIndex == currentPageIndex {
            applySelection()
        } else {
            transitionToPage(at: destination.pageIndex, completion: applySelection)
        }
    }

    func activateKeyboardSelection() {
        if keyboardSelection == nil {
            moveKeyboardSelection(.right)
            return
        }
        guard let selection = keyboardSelection,
              orderedPages.indices.contains(selection.pageIndex),
              let slot = state.pageSlots.first(where: {
                  $0.pageID == orderedPages[selection.pageIndex].id
                      && $0.slotIndex == selection.slotIndex
              }) else { return }
        pulse(slotIndex: slot.slotIndex)
        if let app = slot.appID { onActivateItem(app) }
        else if let id = slot.folderID { openOrganization(.folder(id)) }
    }

    func pulse(slotIndex: Int) {
        guard let item = collectionView?.item(
            at: IndexPath(item: slotIndex, section: 0)
        ) as? LauncherGridCollectionItem else { return }
        let animation = CAKeyframeAnimation(keyPath: "transform.scale")
        animation.values = motionPolicy.usesSpatialMotion ? [1, 1.06, 1] : [1, 0.96, 1]
        animation.duration = motionPolicy.duration(for: 0.18)
        item.view.layer?.add(animation, forKey: "launchpad.activate.feedback")
    }
}

private final class PageSlide: NSAnimation {
    var update: (@MainActor (CGFloat, Bool) -> Void)?
    override var currentProgress: NSAnimation.Progress {
        didSet {
            // Nonblocking NSAnimation advances on its initiating (main) run loop.
            MainActor.assumeIsolated { update?(CGFloat(currentValue), currentProgress >= 1) }
        }
    }
}

@MainActor
private final class LauncherPageGrid: NSCollectionView {
    var pageID: UUID?
    var onScrollWheel: ((NSEvent) -> Void)?
    override func scrollWheel(with event: NSEvent) { onScrollWheel?(event) }
}

@MainActor
private final class LauncherPageViewport: NSView {
    let grid: LauncherPageGrid

    init(grid: LauncherPageGrid) {
        self.grid = grid
        super.init(frame: .zero)
        addSubview(grid)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if grid.frame != bounds {
            grid.frame = bounds
            grid.collectionViewLayout?.invalidateLayout()
        }
    }
}

@MainActor
enum LauncherItemHighlight {
    static func apply(to view: NSView, selected: Bool) {
        view.layer?.cornerRadius = 12
        view.layer?.backgroundColor = selected ? NSColor.white.withAlphaComponent(0.18).cgColor : nil
    }
}

@MainActor
final class LauncherGridCollectionItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("launcher.grid.item")
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var keyboardSelected = false
    private var folderIntent: Bool?
    private var isDraggable = false
    private var editingPolicy: LauncherMotionPolicy?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = .white
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        nameLabel.textColor = .white
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        root.addSubview(iconView)
        root.addSubview(nameLabel)
        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: root.topAnchor),
            iconView.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            iconView.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.82),
            iconView.heightAnchor.constraint(equalTo: iconView.widthAnchor),
            iconView.bottomAnchor.constraint(lessThanOrEqualTo: nameLabel.topAnchor, constant: -2),
            nameLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: -8),
            nameLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: 8),
            nameLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
    }

    private var iconTasks: [Task<Void, Never>] = []

    deinit { iconTasks.forEach { $0.cancel() } }

    func configure(
        iconCache: ApplicationIconCaching?,
        slotIndex: Int,
        accessibilityIdentifier: String,
        app: AppRecord?,
        folder: FolderRecord?,
        folderMembers: [AppRecord] = [],
        showsLabel: Bool,
        labelColor: NSColor,
        labelFontSize: Double,
        isDraggable: Bool
    ) {
        loadViewIfNeeded()
        iconTasks.forEach { $0.cancel() }
        iconTasks.removeAll()
        iconView.contentTintColor = .white
        folderIntent = nil
        self.isDraggable = isDraggable
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityIdentifier(accessibilityIdentifier)
        nameLabel.textColor = labelColor
        nameLabel.font = .systemFont(ofSize: labelFontSize)
        nameLabel.isHidden = !showsLabel
        if let app {
            let name = app.customDisplayName ?? app.localizedName
            iconView.image = NSImage(
                systemSymbolName: app.availability == .available ? "app.fill" : "questionmark.app",
                accessibilityDescription: name
            )
            if let task = iconCache?.loadIcon(for: app, apply: { [weak iconView] image in
                iconView?.contentTintColor = nil
                iconView?.image = image
            }) { iconTasks.append(task) }
            nameLabel.stringValue = name
            view.alphaValue = app.availability == .available ? 1 : 0.58
            view.setAccessibilityLabel(name)
        } else if let folder {
            iconView.contentTintColor = nil
            iconTasks = FolderIconPreview.load(members: folderMembers, side: 128, cache: iconCache) { [weak iconView] image in
                iconView?.image = image
            }
            nameLabel.stringValue = folder.name
            view.alphaValue = 1
            view.setAccessibilityLabel(folder.name)
        } else {
            iconView.image = nil
            nameLabel.stringValue = ""
            view.alphaValue = 1
            view.setAccessibilityLabel("空槽 \(slotIndex + 1)")
        }
    }

    func setEditing(_ editing: Bool, motionPolicy: LauncherMotionPolicy) {
        loadViewIfNeeded()
        let policy = editing && isDraggable ? motionPolicy : nil
        guard editingPolicy != policy else { return }
        editingPolicy = policy
        view.layer?.removeAnimation(forKey: "launchpad.wiggle")
        view.layer?.borderWidth = 0
        guard editing, isDraggable else { return }
        if motionPolicy.usesSpatialMotion {
            let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            animation.values = [-0.018, 0.018, -0.012]
            animation.keyTimes = [0, 0.5, 1]
            animation.duration = motionPolicy.duration(for: 0.28)
            animation.repeatCount = .infinity
            animation.isAdditive = false
            animation.beginTime = CACurrentMediaTime() + Double.random(in: 0...0.12)
            view.layer?.add(animation, forKey: "launchpad.wiggle")
        } else {
            view.layer?.cornerRadius = 12
            view.layer?.borderWidth = 1.5
            view.layer?.borderColor = NSColor.white.withAlphaComponent(0.62).cgColor
        }
        view.setAccessibilityHelp("整理模式；可拖动到空槽或其他页面")
    }

    func setFolderIntent(_ ready: Bool?) {
        folderIntent = ready
        updateHighlight()
    }

    func setKeyboardSelected(_ selected: Bool) {
        loadViewIfNeeded()
        keyboardSelected = selected
        view.setAccessibilitySelected(selected)
        view.setAccessibilityValue(selected ? "已选择" : "")
        updateHighlight()
    }

    private func updateHighlight() {
        view.layer?.cornerRadius = 12
        if let folderIntent {
            view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(folderIntent ? 0.42 : 0.15).cgColor
        } else {
            LauncherItemHighlight.apply(to: view, selected: keyboardSelected)
        }
    }

}

@MainActor
private final class LauncherPageControlsView: NSView {
    private let onSelect: (UUID) -> Void
    private let onSelectSearchPage: (Int) -> Void
    private let onCreate: () -> Void
    private let onMove: (UUID, Int) -> Void
    private let onRename: (UUID) -> Void
    private let onDelete: (UUID) -> Void
    private let nameLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let dotStack = NSStackView()
    private let addButton = NSButton()
    private var pages: [PageRecord] = []
    private var displayedPageName = ""
    private var isEditingMode = false
    private var isSearchMode = false

    init(
        onSelect: @escaping (UUID) -> Void,
        onSelectSearchPage: @escaping (Int) -> Void,
        onCreate: @escaping () -> Void,
        onMove: @escaping (UUID, Int) -> Void,
        onRename: @escaping (UUID) -> Void,
        onDelete: @escaping (UUID) -> Void
    ) {
        self.onSelect = onSelect
        self.onSelectSearchPage = onSelectSearchPage
        self.onCreate = onCreate
        self.onMove = onMove
        self.onRename = onRename
        self.onDelete = onDelete
        super.init(frame: .zero)
        nameLabel.alignment = .center
        nameLabel.textColor = NSColor.white.withAlphaComponent(0.78)
        nameLabel.font = .systemFont(ofSize: 11, weight: .medium)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setAccessibilityIdentifier("launcher.interaction.status")
        dotStack.orientation = .horizontal
        dotStack.alignment = .centerY
        dotStack.spacing = 5
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.documentView = dotStack
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addButton.title = "+"
        addButton.isBordered = false
        addButton.font = .systemFont(ofSize: 17, weight: .medium)
        addButton.contentTintColor = NSColor.white.withAlphaComponent(0.72)
        addButton.target = self
        addButton.action = #selector(createPage)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.setAccessibilityIdentifier("launcher.page.add")
        addButton.setAccessibilityLabel("新建空白页面")
        addSubview(nameLabel)
        addSubview(scrollView)
        addSubview(addButton)
        NSLayoutConstraint.activate([
            nameLabel.topAnchor.constraint(equalTo: topAnchor),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            nameLabel.heightAnchor.constraint(equalToConstant: 14),
            scrollView.topAnchor.constraint(equalTo: nameLabel.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            scrollView.centerXAnchor.constraint(equalTo: centerXAnchor, constant: -10),
            scrollView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -72),
            scrollView.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            addButton.leadingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: 6),
            addButton.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            addButton.widthAnchor.constraint(equalToConstant: 24),
            addButton.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(
        pages: [PageRecord],
        selectedPageID: UUID,
        slotCounts: [UUID: Int],
        showsPageNames: Bool
    ) {
        isSearchMode = false
        addButton.isHidden = false
        self.pages = pages
        dotStack.arrangedSubviews.forEach {
            dotStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for (index, page) in pages.enumerated() {
            let button = NSButton(title: "", target: self, action: #selector(selectPage(_:)))
            button.tag = index
            button.isBordered = false
            button.setAccessibilityIdentifier("launcher.page.\(page.id.uuidString)")
            button.setAccessibilityLabel(page.name ?? "第 \(index + 1) 页")
            button.menu = makeMenu(
                for: page,
                index: index,
                isEmpty: slotCounts[page.id, default: 0] == 0
            )
            dotStack.addArrangedSubview(button)
        }
        select(selectedPageID, showsPageNames: showsPageNames)
        dotStack.frame = NSRect(origin: .zero, size: dotStack.fittingSize)
    }

    func select(_ selectedPageID: UUID, showsPageNames: Bool) {
        for case let button as NSButton in dotStack.arrangedSubviews where pages.indices.contains(button.tag) {
            let selected = pages[button.tag].id == selectedPageID
            let title = selected ? "●" : "○"
            guard button.title != title else { continue }
            button.title = title
            button.font = .systemFont(ofSize: selected ? 10 : 11)
            button.contentTintColor = NSColor.white.withAlphaComponent(selected ? 0.90 : 0.48)
        }
        let selectedPage = pages.first(where: { $0.id == selectedPageID })
        let shouldShowName = showsPageNames || selectedPage?.showsName == true
        displayedPageName = shouldShowName ? (selectedPage?.name ?? "") : ""
        nameLabel.stringValue = isEditingMode ? "整理模式" : displayedPageName
        nameLabel.setAccessibilityLabel(nameLabel.stringValue)
        nameLabel.setAccessibilityValue(nameLabel.stringValue)
    }

    func updateSearch(
        pageCount: Int,
        selectedPageIndex: Int,
        resultCount: Int,
        isLoading: Bool
    ) {
        isSearchMode = true
        pages = []
        addButton.isHidden = true
        dotStack.arrangedSubviews.forEach {
            dotStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        if pageCount > 1 {
            for index in 0..<pageCount {
                let selected = index == selectedPageIndex
                let button = NSButton(
                    title: selected ? "●" : "○",
                    target: self,
                    action: #selector(selectSearchPage(_:))
                )
                button.tag = index
                button.isBordered = false
                button.font = .systemFont(ofSize: selected ? 10 : 11)
                button.contentTintColor = NSColor.white.withAlphaComponent(
                    selected ? 0.90 : 0.48
                )
                button.setAccessibilityIdentifier("launcher.search.page.\(index)")
                button.setAccessibilityLabel("搜索结果第 \(index + 1) 页")
                dotStack.addArrangedSubview(button)
            }
        }
        displayedPageName = isLoading
            ? "正在搜索"
            : (resultCount == 0 ? "未找到应用" : "找到 \(resultCount) 个应用")
        nameLabel.stringValue = displayedPageName
        nameLabel.setAccessibilityLabel(displayedPageName)
        nameLabel.setAccessibilityValue(displayedPageName)
        dotStack.frame = NSRect(origin: .zero, size: dotStack.fittingSize)
        scrollView.documentView = dotStack
    }

    func setEditing(_ editing: Bool) {
        isEditingMode = editing
        nameLabel.stringValue = editing && !isSearchMode ? "整理模式" : displayedPageName
        nameLabel.setAccessibilityLabel(nameLabel.stringValue)
        nameLabel.setAccessibilityValue(nameLabel.stringValue)
        setAccessibilityHelp(editing ? "按 Escape 退出整理模式" : nil)
    }

    func setInteractionStatus(_ status: String) {
        nameLabel.stringValue = status
        nameLabel.setAccessibilityLabel(status)
        nameLabel.setAccessibilityValue(status)
    }

    func setPagingFeedback(progress: CGFloat) {
        let clampedProgress = max(0, min(1, progress))
        dotStack.alphaValue = 0.55 + clampedProgress * 0.45
        if clampedProgress > 0, !isEditingMode {
            nameLabel.stringValue = "正在切换页面"
        } else if !isEditingMode {
            nameLabel.stringValue = displayedPageName
        }
        nameLabel.setAccessibilityLabel(nameLabel.stringValue)
        nameLabel.setAccessibilityValue(nameLabel.stringValue)
    }

    private func makeMenu(for page: PageRecord, index: Int, isEmpty: Bool) -> NSMenu {
        let menu = NSMenu()
        let moveLeft = NSMenuItem(title: "向左移动", action: #selector(movePageLeft(_:)), keyEquivalent: "")
        let moveRight = NSMenuItem(title: "向右移动", action: #selector(movePageRight(_:)), keyEquivalent: "")
        let rename = NSMenuItem(title: "重命名…", action: #selector(renamePage(_:)), keyEquivalent: "")
        let delete = NSMenuItem(title: "删除空白页", action: #selector(deletePage(_:)), keyEquivalent: "")
        for item in [moveLeft, moveRight, rename, delete] {
            item.target = self
            item.representedObject = page.id.uuidString
        }
        moveLeft.isEnabled = index > 0
        moveRight.isEnabled = index < pages.count - 1
        delete.isEnabled = isEmpty && pages.count > 1
        menu.items = [moveLeft, moveRight, .separator(), rename, delete]
        return menu
    }

    @objc private func selectPage(_ sender: NSButton) {
        guard pages.indices.contains(sender.tag) else { return }
        onSelect(pages[sender.tag].id)
    }

    @objc private func selectSearchPage(_ sender: NSButton) {
        onSelectSearchPage(sender.tag)
    }

    @objc private func createPage() { onCreate() }

    @objc private func movePageLeft(_ sender: NSMenuItem) {
        guard let pageID = representedPageID(sender),
              let index = pages.firstIndex(where: { $0.id == pageID }),
              index > 0 else { return }
        onMove(pageID, index - 1)
    }

    @objc private func movePageRight(_ sender: NSMenuItem) {
        guard let pageID = representedPageID(sender),
              let index = pages.firstIndex(where: { $0.id == pageID }),
              index < pages.count - 1 else { return }
        onMove(pageID, index + 1)
    }

    @objc private func renamePage(_ sender: NSMenuItem) {
        guard let pageID = representedPageID(sender) else { return }
        onRename(pageID)
    }

    @objc private func deletePage(_ sender: NSMenuItem) {
        guard let pageID = representedPageID(sender) else { return }
        onDelete(pageID)
    }

    private func representedPageID(_ sender: NSMenuItem) -> UUID? {
        (sender.representedObject as? String).flatMap(UUID.init(uuidString:))
    }
}

@MainActor
private final class LauncherBackgroundView: NSView {
    private let onBlankClick: () -> Void
    private let fallbackView = AppearanceGradientView()
    private let wallpaperImageView = NSImageView()
    private let shadeView = NSView()
    private var contentSubviews: [NSView] = []

    init(onBlankClick: @escaping () -> Void) {
        self.onBlankClick = onBlankClick
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("launcher.background")
        setAccessibilityLabel("本地渐变背景")
        fallbackView.translatesAutoresizingMaskIntoConstraints = false
        wallpaperImageView.translatesAutoresizingMaskIntoConstraints = false
        wallpaperImageView.imageScaling = .scaleAxesIndependently
        wallpaperImageView.alphaValue = 0
        shadeView.translatesAutoresizingMaskIntoConstraints = false
        shadeView.wantsLayer = true
        shadeView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.26).cgColor
        addSubview(fallbackView)
        addSubview(wallpaperImageView)
        addSubview(shadeView)
        for backgroundSubview in [fallbackView, wallpaperImageView, shadeView] {
            NSLayoutConstraint.activate([
                backgroundSubview.leadingAnchor.constraint(equalTo: leadingAnchor),
                backgroundSubview.trailingAnchor.constraint(equalTo: trailingAnchor),
                backgroundSubview.topAnchor.constraint(equalTo: topAnchor),
                backgroundSubview.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    func addContentSubview(_ subview: NSView) {
        contentSubviews.append(subview)
        addSubview(subview, positioned: .above, relativeTo: shadeView)
    }

    func applyAppearance(_ settings: LaunchpadSettings) {
        switch settings.appearanceMode {
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .system: appearance = nil
        }
        let tint = settings.backgroundTint
        let alpha = 1 - settings.backgroundBrightness * (1 - tint.alpha)
        let weight = alpha > 0 ? tint.alpha / alpha : 0
        shadeView.layer?.backgroundColor = NSColor(srgbRed: tint.red * weight, green: tint.green * weight,
                                                   blue: tint.blue * weight, alpha: alpha).cgColor
    }

    func showWallpaper(_ image: NSImage) {
        wallpaperImageView.image = image
        wallpaperImageView.alphaValue = 1
        setAccessibilityLabel("已模糊的桌面壁纸背景")
    }

    func showFallbackGradient() {
        wallpaperImageView.image = nil
        wallpaperImageView.alphaValue = 0
        setAccessibilityLabel("本地渐变背景")
    }

    func prepareForOpening(motionPolicy: LauncherMotionPolicy) {
        shadeView.alphaValue = 0.12
        for subview in contentSubviews {
            subview.wantsLayer = true
            subview.alphaValue = 0
            subview.layer?.setAffineTransform(
                motionPolicy.usesSpatialMotion
                    ? CGAffineTransform(scaleX: 0.96, y: 0.96)
                    : .identity
            )
        }
    }

    func animateOpening(motionPolicy: LauncherMotionPolicy) {
        let duration = motionPolicy.duration(for: 0.30)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shadeView.animator().alphaValue = 1
            for subview in contentSubviews {
                subview.animator().alphaValue = 1
            }
        }
        guard motionPolicy.usesSpatialMotion else { return }
        for subview in contentSubviews {
            animateScale(
                of: subview,
                from: 0.96,
                to: 1,
                duration: duration,
                key: "launchpad.open.scale"
            )
        }
    }

    func animateClosing(
        motionPolicy: LauncherMotionPolicy,
        completion: @escaping () -> Void
    ) {
        let duration = motionPolicy.duration(for: 0.24)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            shadeView.animator().alphaValue = 0.08
            wallpaperImageView.animator().alphaValue = 0
            for subview in contentSubviews {
                subview.animator().alphaValue = 0
            }
        } completionHandler: {
            completion()
        }
        guard motionPolicy.usesSpatialMotion else { return }
        for subview in contentSubviews {
            animateScale(
                of: subview,
                from: 1,
                to: 0.97,
                duration: duration,
                key: "launchpad.close.scale"
            )
        }
    }

    private func animateScale(
        of view: NSView,
        from: CGFloat,
        to: CGFloat,
        duration: TimeInterval,
        key: String
    ) {
        guard let layer = view.layer else { return }
        let animation = CABasicAnimation(keyPath: "transform.scale")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(scaleX: to, y: to))
        CATransaction.commit()
        layer.add(animation, forKey: key)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hitView = super.hitTest(point) else { return nil }
        var ancestor: NSView? = hitView
        while let candidate = ancestor, candidate !== self {
            if candidate is NSControl || candidate is NSTextView || candidate is OrganizationPanel {
                return hitView
            }
            if candidate is LauncherPageViewport { return hitView }
            ancestor = candidate.superview
        }
        return self
    }

    override func mouseDown(with event: NSEvent) { onBlankClick() }
}

@MainActor
private final class AppearanceGradientView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let colors: [NSColor] = isDark
            ? [
                NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.16, alpha: 1),
                NSColor(calibratedRed: 0.17, green: 0.20, blue: 0.29, alpha: 1),
                NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.23, alpha: 1),
            ]
            : [
                NSColor(calibratedRed: 0.42, green: 0.57, blue: 0.75, alpha: 1),
                NSColor(calibratedRed: 0.69, green: 0.64, blue: 0.78, alpha: 1),
                NSColor(calibratedRed: 0.37, green: 0.59, blue: 0.68, alpha: 1),
            ]
        NSGradient(colors: colors)?.draw(in: bounds, angle: 32)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private extension LauncherViewController {
    func pageSlot(at point: NSPoint) -> PageSlot? {
        guard let index = slotIndex(atRootPoint: point) else { return nil }
        return state.pageSlots.first { $0.pageID == selectedPage.id && $0.slotIndex == index }
    }

    func trackFolderHover(_ point: NSPoint) {
        let source: UUID?
        if panelDragging, case let .app(id)? = panelPress?.item {
            source = id
        } else {
            source = state.pageSlots.first { $0.id == dragSourceSlotID }?.appID
        }
        let overPanel = organizationPanel.map { $0.bounds.contains($0.convert(point, from: view)) } ?? false
        let target = overPanel ? nil : pageSlot(at: point)?.appID
        let candidate = source == nil || target == source || isTransitioningPage ? nil : target
        folderHover.update(target: candidate, point: point, time: ProcessInfo.processInfo.systemUptime)
        if source != nil {
            let armed = candidate.map { folderReady($0, at: point) } ?? false
            let index = slotIndex(atRootPoint: point)
            let item = candidate == nil ? nil : index.flatMap { collectionView?.item(at: IndexPath(item: $0, section: 0)) as? LauncherGridCollectionItem }
            if highlightedFolderTarget !== item { highlightedFolderTarget?.setFolderIntent(nil) }
            highlightedFolderTarget = item
            item?.setFolderIntent(armed)
            pageControls?.setInteractionStatus(candidate == nil ? "拖动中" : (armed ? "松开以创建文件夹" : "停留以创建文件夹"))
        }
    }

    func folderReady(_ target: UUID, at point: NSPoint) -> Bool {
        !isTransitioningPage && folderHover.isReady(for: target, point: point, time: ProcessInfo.processInfo.systemUptime)
    }

    func toggleOrganization(_ scope: OrganizationScope) {
        if organizationPanel?.scope == scope { closeOrganization() }
        else { openOrganization(scope) }
    }

    func openOrganization(_ scope: OrganizationScope) {
        if isSearchActive { clearSearch() }
        view.window?.makeFirstResponder(view)
        cancelTransientInteraction()
        closeOrganization()
        guard let content = safeContentView else { return }
        let width = min(scope == .drawer ? 470 : 560, content.bounds.width)
        let height = min(350, max(140, content.bounds.height - 110))
        let panel = OrganizationPanel(scope: scope, frame: NSRect(
            x: (content.bounds.width - width) / 2,
            y: (content.bounds.height - height) / 2,
            width: width, height: height))
        content.addSubview(panel)
        organizationPanel = panel
        if case .tag = scope {
            gridViewport?.isHidden = true
            pageControls?.isHidden = true
        }
        panel.onPage = { [weak self, weak panel] direction in
            guard let panel, (0..<panel.pageCount).contains(panel.page + direction) else { return }
            panel.page += direction
            panel.selected = nil
            self?.renderOrganization()
        }
        panel.onActivate = { [weak self] item in self?.activate(item) }
        renderOrganization()
        if case .folder = scope { panel.animateOpening(policy: motionPolicy) }
    }

    func closeOrganization() {
        organizationPanel?.removeFromSuperview()
        organizationPanel = nil
        gridViewport?.isHidden = false
        pageControls?.isHidden = false
        tagChips.forEach { $0.state = .off }
    }

    func renderOrganization() {
        guard let panel = organizationPanel else { return }
        if case let .tag(id) = panel.scope {
            guard let tag = state.tags.first(where: { $0.id == id }) else { closeOrganization(); return }
            for chip in tagChips { chip.state = chip.identifier?.rawValue == tag.id.uuidString ? .on : .off }
        }
        panel.render(state, iconCache: iconCache) { [weak self, weak panel] in
            guard let self, let panel else { return }
            switch panel.scope {
            case .drawer:
                let ids = self.state.unorganizedApps.map(\.id)
                let pages = (ids.count + self.gridCapacity - 1) / self.gridCapacity
                self.confirm("全部自动排列", "将把 \(ids.count) 个应用放入 \(pages) 个新页面，保留现有空位。", "排列") {
                    self.run(.arrange(ids))
                }
            case let .folder(id): self.renameFolder(id)
            case .tag: break
            }
        }
    }

    func activate(_ item: OrganizationItem) {
        switch item {
        case let .app(id): onActivateItem(id)
        case let .folder(id): openOrganization(.folder(id))
        }
    }

    func organizationPointer(_ event: NSEvent) -> Bool? {
        let point = view.convert(event.locationInWindow, from: nil)
        let panel = organizationPanel
        let local = panel?.convert(point, from: view) ?? .zero
        let inside = panel?.bounds.contains(local) == true
        let index = inside ? panel?.cells.first(where: { $0.value.frame.contains(local) })?.key : nil
        let item = index.flatMap { panel?.items[$0] }
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            var target = item
            if panel == nil {
                if isSearchActive { target = searchResult(atRootPoint: point).map { .app($0.result.appID) } }
                else if let slot = pageSlot(at: point) { target = slot.appID.map(OrganizationItem.app) ?? slot.folderID.map(OrganizationItem.folder) }
            }
            if let target {
                isTrackingOrganizationMenu = true
                defer { isTrackingOrganizationMenu = false }
                NSMenu.popUpContextMenu(contextMenu(target), with: event, for: view)
                return true
            }
            return inside
        }
        if event.type == .leftMouseDragged || event.type == .leftMouseUp, let press = panelPress {
            if event.type == .leftMouseUp {
                defer { endPanelDrag() }
                if panelDragging {
                    guard case let .app(app) = press.item else { return true }
                    if inside, case let .folder(id)? = panel?.scope, let index {
                        run(.intoFolder(app, id, index: index))
                    } else if !inside {
                        if drawerButton.isEnabled && drawerButton.bounds.contains(drawerButton.convert(point, from: view)) { run(.unorganize(app)) }
                        else if let target = pageSlot(at: point)?.folderID { run(.intoFolder(app, target, index: nil)) }
                        else if let other = pageSlot(at: point)?.appID, folderReady(other, at: point) { run(.group(app, over: other)) }
                        else if let destination = slotIndex(atRootPoint: point) { run(.place(app, selectedPage.id, destination)) }
                    }
                } else if item == press.item { activate(press.item) }
                return true
            }
            guard case let .app(id) = press.item,
                  state.apps.contains(where: { $0.id == id && $0.organizationState != .hidden }),
                  hypot(point.x - press.origin.x, point.y - press.origin.y) >= interactionConfiguration.dragMovementThreshold || panelDragging else { return true }
            if !panelDragging {
                panelDragging = true
                let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
                preview.image = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil)
                view.addSubview(preview)
                dragPreview = preview
                nextPanelPageTime = ProcessInfo.processInfo.systemUptime + 0.5
                startEdgeHoverTimer()
            }
            if !inside { closeOrganization() }
            updateDrag(pointer: point)
            return true
        }
        if event.type == .leftMouseDown, panel != nil {
            if inside {
                if let item {
                    panelPress = (item, point)
                    panel?.selected = index
                    renderOrganization()
                    return true
                }
                return false
            }
            let header = [filterButton, drawerButton, gearButton, searchField].compactMap { $0 }.contains { !$0.isHidden && $0.bounds.contains($0.convert(point, from: view)) }
            if header || tagChips.contains(where: { !$0.isHidden && $0.bounds.contains($0.convert(point, from: view)) }) { return false }
            closeOrganization()
            return true
        }
        return inside ? false : nil
    }

    func endPanelDrag() {
        panelPress = nil
        panelDragging = false
        cleanUpDragPreview()
    }

    func run(_ command: OrganizationCommand) {
        do { try onOrganize(command) } catch { present(error: error) }
    }

    func rebuildTagChips() {
        tagChips.forEach { $0.removeFromSuperview() }
        tagChips = state.tags.sorted { $0.order < $1.order }.map { tag in
            let chip = ActionButton(tag.name) { [weak self] in self?.toggleOrganization(.tag(tag.id)) }
            chip.identifier = NSUserInterfaceItemIdentifier(tag.id.uuidString)
            chip.setAccessibilityIdentifier(tag.kind == .hiddenSystem ? "launcher.tag.hidden" : "launcher.tag." + tag.id.uuidString)
            chip.setAccessibilityLabel(tag.name)
            chip.setButtonType(.toggle)
            chip.bezelStyle = .accessoryBarAction
            chip.image = NSImage(systemSymbolName: tag.kind == .hiddenSystem ? "eye.slash" : "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [Self.color(tag.color)]))
            chip.imagePosition = .imageLeading
            chip.toolTip = tag.name
            safeContentView?.addSubview(chip)
            return chip
        }
        if let searchField, let content = safeContentView { layoutTags(below: searchField, width: content.bounds.width) }
    }

    func layoutTags(below search: NSSearchField, width: CGFloat) {
        let limit = max(0, width - 20)
        var rowWidth: CGFloat = 76
        for chip in tagChips {
            let w = min(150, max(60, chip.intrinsicContentSize.width + 10))
            chip.isHidden = rowWidth + w + 4 > limit
            if !chip.isHidden {
                chip.frame.size = NSSize(width: w, height: 26)
                rowWidth += w + 4
            }
        }
        var x = (width - rowWidth) / 2
        let y = search.frame.minY - 29
        for chip in tagChips where !chip.isHidden {
            chip.frame.origin = NSPoint(x: x, y: y)
            x += chip.frame.width + 4
        }
        filterButton.frame = NSRect(x: x, y: y, width: 76, height: 27)
    }

    func showFilters() {
        let menu = NSMenu()
        for tag in state.tags.sorted(by: { $0.order < $1.order }) {
            let item = ActionMenuItem(tag.name) { [weak self] in self?.toggleOrganization(.tag(tag.id)) }
            item.state = organizationPanel?.scope == .tag(tag.id) ? .on : .off
            let swatch = NSImage(systemSymbolName: tag.kind == .hiddenSystem ? "eye.slash" : "circle.fill", accessibilityDescription: nil)
            item.image = swatch?.withSymbolConfiguration(.init(paletteColors: [Self.color(tag.color)]))
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("新建标签…") { [weak self] in self?.editTag(nil) })
        for tag in state.tags.filter({ $0.kind == .user }) {
            let actions = NSMenu()
            actions.addItem(ActionMenuItem("编辑名称和颜色…") { [weak self] in self?.editTag(tag) })
            actions.addItem(ActionMenuItem("删除标签…") { [weak self] in
                self?.confirm("删除“\(tag.name)”？", "应用和文件夹将保留。", "删除") { self?.run(.deleteTag(tag.id)) }
            })
            let item = NSMenuItem(title: "管理“\(tag.name)”", action: nil, keyEquivalent: "")
            item.submenu = actions
            menu.addItem(item)
        }
        isTrackingOrganizationMenu = true
        defer { isTrackingOrganizationMenu = false }
        menu.popUp(positioning: nil, at: .zero, in: filterButton)
    }

    static func color(_ color: CodableColor) -> NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    func editTag(_ tag: TagRecord?) {
        let color = NSColorWell(frame: NSRect(x: 0, y: 0, width: 52, height: 26))
        color.color = Self.color(tag?.color ?? .accent)
        edit("标签名称和颜色", value: tag?.name ?? "", extra: color) { [weak self] name in
            guard let rgb = color.color.usingColorSpace(.sRGB) else { return }
            self?.run(.saveTag(tag?.id, name, CodableColor(red: rgb.redComponent, green: rgb.greenComponent,
                                                         blue: rgb.blueComponent, alpha: rgb.alphaComponent)))
        }
    }

    internal func contextMenu(_ item: OrganizationItem) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let tagMenu = NSMenu()
        for tag in state.tags.filter({ $0.kind == .user }).sorted(by: { $0.order < $1.order }) {
            let action = ActionMenuItem(tag.name) { [weak self] in self?.run(.toggleTag(item, tag.id)) }
            switch item {
            case let .app(id): action.state = state.appTagLinks.contains { $0.appID == id && $0.tagID == tag.id } ? .on : .off
            case let .folder(id): action.state = state.folderTagLinks.contains { $0.folderID == id && $0.tagID == tag.id } ? .on : .off
            }
            tagMenu.addItem(action)
        }
        tagMenu.addItem(ActionMenuItem("新建标签…") { [weak self] in self?.editTag(nil) })
        let tags = NSMenuItem(title: "标签", action: nil, keyEquivalent: "")
        tags.submenu = tagMenu
        switch item {
        case let .folder(id):
            menu.addItem(ActionMenuItem("打开") { [weak self] in self?.openOrganization(.folder(id)) })
            menu.addItem(ActionMenuItem("重命名…") { [weak self] in self?.renameFolder(id) })
            menu.addItem(tags)
            if !state.folderSlots.contains(where: { $0.folderID == id }) {
                menu.addItem(ActionMenuItem("删除空文件夹") { [weak self] in self?.run(.deleteEmptyFolder(id)) })
            }
        case let .app(id):
            guard let app = state.apps.first(where: { $0.id == id }) else { return menu }
            let open = ActionMenuItem("打开") { [weak self] in self?.onActivateItem(id) }
            let reveal = ActionMenuItem("在 Finder 中显示") { [weak self] in
                guard let self, let path = app.canonicalPath else { return }
                if !self.organizationWorkspace.reveal(path) { self.inform("无法在 Finder 中显示", "请确认应用仍位于原位置。") }
            }
            open.isEnabled = app.availability == .available
            reveal.isEnabled = open.isEnabled && app.canonicalPath != nil
            if !open.isEnabled { open.toolTip = "应用暂时缺失" }
            if !reveal.isEnabled { reveal.toolTip = "应用位置不可用" }
            menu.addItem(open)
            menu.addItem(reveal)
            menu.addItem(ActionMenuItem("登录时打开…") { [weak self] in
                self?.confirm("管理登录项", "macOS 要求在“系统设置 → 通用 → 登录项与扩展”中手动添加或移除其他应用。", "打开系统设置") {
                    self?.organizationWorkspace.openLoginSettings()
                }
            })
            menu.addItem(tags)
            if app.organizationState == .hidden {
                menu.addItem(ActionMenuItem("恢复到未整理区") { [weak self] in self?.run(.restore(id)) })
            } else {
                let move = ActionMenuItem("移到未整理区") { [weak self] in self?.run(.unorganize(id)) }
                move.isEnabled = app.organizationState != .unorganized
                if !move.isEnabled { move.toolTip = "已在未整理区" }
                menu.addItem(move)
                menu.addItem(ActionMenuItem("隐藏") { [weak self] in self?.run(.hide(id)) })
            }
            menu.addItem(ActionMenuItem("编辑显示名称…") { [weak self] in
                self?.edit("显示名称（留空以恢复原名）", value: app.customDisplayName ?? "") { self?.run(.displayName(id, $0)) }
            })
            menu.addItem(ActionMenuItem("编辑搜索别名…") { [weak self] in
                let names = self?.state.aliases.filter { $0.appID == id }.sorted { $0.order < $1.order }.map(\.value) ?? []
                self?.edit("搜索别名（每行一个）", value: names.joined(separator: "\n"), multiline: true) {
                    self?.run(.aliases(id, $0.components(separatedBy: .newlines)))
                }
            })
        }
        return menu
    }

    func renameFolder(_ id: UUID) {
        guard let folder = state.folders.first(where: { $0.id == id }) else { return }
        edit("文件夹名称", value: folder.name) { [weak self] in self?.run(.renameFolder(id, $0)) }
    }

    func edit(_ title: String, value: String, extra: NSView? = nil, multiline: Bool = false, save: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 26)
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 260, height: 120))
        text.isRichText = false
        text.string = value
        let editor: NSView = multiline ? text : field
        if let extra {
            let stack = NSStackView(views: [editor, extra])
            editor.widthAnchor.constraint(equalToConstant: editor.frame.width).isActive = true
            stack.frame.size = NSSize(width: 325, height: editor.frame.height)
            alert.accessoryView = stack
        } else {
            alert.accessoryView = editor
        }
        alert.window.initialFirstResponder = editor
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { save(multiline ? text.string : field.stringValue) }
        }
    }

    func confirm(_ title: String, _ detail: String, _ action: String, perform: @escaping () -> Void) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { perform() } }
    }

    func inform(_ title: String, _ detail: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }
}
