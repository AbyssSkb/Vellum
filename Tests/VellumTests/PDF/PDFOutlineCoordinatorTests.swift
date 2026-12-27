@preconcurrency import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF outline coordinator")
struct PDFOutlineCoordinatorTests {
    @Test
    func openingAndFocusingOutlineKeepsShortRootTitleInPlace() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        let root = PDFOutlineItem(id: "0", title: "Scales and relationships", destination: nil,
                                  pageIndex: 3, parent: nil)
        root.children = [PDFOutlineItem(id: "0.0", title: "Detail", destination: nil,
                                        pageIndex: 3, parent: root)]
        let host = NSHostingView(rootView: PDFOutlineView(
            items: [root], tabID: UUID(), documentID: ObjectIdentifier(document),
            focusGeneration: 0, appState: appState, language: .english
        ))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 256, height: 220),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let outline = try #require(descendants(host).compactMap { $0 as? PDFOutlineKeyView }.first)
        let cell = try #require(outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? PDFOutlineCellView)
        cell.layoutSubtreeIfNeeded()
        let textField = try #require(cell.textField)
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        #expect(textField.font == font)
        let titleFrame = cell.titleView.convert(cell.titleView.bounds, to: outline)
        let textFrame = textField.convert(textField.bounds, to: outline)
        await nextTestMainQueueTurn()
        host.layoutSubtreeIfNeeded()
        #expect(textField.font == font)
        #expect(cell.titleView.convert(cell.titleView.bounds, to: outline) == titleFrame)
        #expect(textField.convert(textField.bounds, to: outline) == textFrame)
        #expect(cell.titleView.bounds.width > cell.titleView.intrinsicContentSize.width)
        window.makeFirstResponder(outline)
        await nextTestMainQueueTurn()
        host.layoutSubtreeIfNeeded()
        #expect(textField.font == font)
        #expect(cell.titleView.convert(cell.titleView.bounds, to: outline) == titleFrame)
        #expect(textField.convert(textField.bounds, to: outline) == textFrame)
    }

    @Test
    func expandingNestedOutlineKeepsTitlesAndPageNumbersInPlace() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let root = PDFOutlineItem(id: "0", title: "A long chapter name whose truncation must stay stable while expanding",
                                  destination: PDFDestination(page: document.page(at: 0)!, at: .zero),
                                  pageIndex: 0, parent: nil)
        let child = PDFOutlineItem(id: "0.0", title: root.title, destination: root.destination,
                                   pageIndex: 1233, parent: root)
        let grandchild = PDFOutlineItem(id: "0.0.0", title: root.title, destination: root.destination,
                                        pageIndex: 1233, parent: child)
        grandchild.children = [PDFOutlineItem(id: "0.0.0.0", title: "Fourth level", destination: root.destination,
                                             pageIndex: 0, parent: grandchild)]
        let childSibling = PDFOutlineItem(id: "0.0.1", title: "Last section", destination: root.destination,
                                          pageIndex: 0, parent: child)
        let rootSibling = PDFOutlineItem(id: "0.1", title: "Last chapter section", destination: root.destination,
                                         pageIndex: 0, parent: root)
        child.children = [grandchild, childSibling]
        root.children = [child, rootSibling]
        let host = NSHostingView(rootView: PDFOutlineView(
            items: [root], tabID: UUID(), documentID: ObjectIdentifier(document),
            focusGeneration: 0, appState: appState, language: .english
        ))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 256, height: 220),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        await nextTestMainQueueTurn()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let outline = try #require(descendants(host).compactMap { $0 as? PDFOutlineKeyView }.first)
        let firstCell = try #require(outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? PDFOutlineCellView)
        host.layoutSubtreeIfNeeded()
        let titleWidth = firstCell.titleView.bounds.width
        let pageRight = firstCell.pageNumberField.convert(firstCell.pageNumberField.bounds, to: outline).maxX
        let firstFrame = outline.frameOfCell(atColumn: 0, row: 0)

        outline.expandItem(child)
        outline.expandItem(grandchild)
        await nextTestMainQueueTurn()
        host.layoutSubtreeIfNeeded()
        #expect(outline.frameOfCell(atColumn: 0, row: 0) == firstFrame)
        #expect(firstCell.titleView.bounds.width == titleWidth)
        #expect(firstCell.pageNumberField.convert(firstCell.pageNumberField.bounds, to: outline).maxX == pageRight)
        let rowIndex = outline.row(forItem: grandchild)
        outline.selectRowIndexes(IndexSet(integer: rowIndex), byExtendingSelection: false)
        let nestedCell = try #require(outline.view(atColumn: 0, row: rowIndex, makeIfNecessary: true) as? PDFOutlineCellView)
        let rootRow = try #require(outline.rowView(atRow: 0, makeIfNecessary: true) as? VellumOutlineRowView)
        let nestedRow = try #require(outline.rowView(atRow: rowIndex, makeIfNecessary: true) as? VellumOutlineRowView)
        host.layoutSubtreeIfNeeded()
        nestedCell.layoutSubtreeIfNeeded()
        #expect(nestedCell.pageNumberField.convert(nestedCell.pageNumberField.bounds, to: outline).maxX == pageRight)
        #expect(nestedRow.roundedBackgroundRect().minX - rootRow.roundedBackgroundRect().minX
                == CGFloat(outline.level(forItem: grandchild)) * outline.indentationPerLevel)
        #expect(nestedRow.roundedBackgroundRect().maxX == rootRow.roundedBackgroundRect().maxX)
        let leafIndex = outline.row(forItem: grandchild.children[0])
        let leafRow = try #require(outline.rowView(atRow: leafIndex, makeIfNecessary: true) as? VellumOutlineRowView)
        #expect(leafRow.roundedBackgroundRect().minX > nestedRow.roundedBackgroundRect().minX)
        #expect(leafRow.roundedBackgroundRect().minX < outline.frameOfCell(atColumn: 0, row: leafIndex).minX)

        let leafGuides = leafRow.hierarchyGuideSegments()
        #expect(leafGuides.count == 4)
        #expect(leafGuides[0].start.x == outline.frameOfOutlineCell(atRow: rowIndex).midX)
        #expect(leafGuides[0].end.y == leafRow.bounds.midY)
        #expect(leafGuides[1].start.y == leafGuides[1].end.y)
        #expect(leafGuides[1].start.x == leafGuides[0].start.x)
        #expect(leafGuides[1].end.x > leafGuides[1].start.x)
        #expect(leafGuides[1].end.x < outline.frameOfCell(atColumn: 0, row: leafIndex).minX)
        #expect(leafGuides[2].end.y == leafRow.bounds.maxY)
        #expect(leafGuides[3].start.x == outline.frameOfOutlineCell(atRow: 0).midX)
        let lastRow = try #require(outline.rowView(atRow: outline.row(forItem: rootSibling), makeIfNecessary: true)
                                  as? VellumOutlineRowView)
        let lastGuides = lastRow.hierarchyGuideSegments()
        #expect(lastGuides.count == 2)
        #expect(lastGuides[0].end.y == lastRow.bounds.midY)
        #expect(rootRow.hierarchyGuideSegments().count == 1)
        outline.collapseItem(root, collapseChildren: true)
        #expect(rootRow.hierarchyGuideSegments().isEmpty)
    }

    @Test
    func cachedOutlineDropsOldDestinationsAndRelocalizesUnnamedItems() throws {
        func makeDocument() -> PDFDocument {
            let document = PDFDocument()
            let page = PDFPage()
            document.insert(page, at: 0)
            let root = PDFOutline()
            let child = PDFOutline()
            child.destination = PDFDestination(page: page, at: .zero)
            root.insertChild(child, at: 0)
            document.outlineRoot = root
            return document
        }
        let cache = PDFOutlineCache()
        let first = makeDocument()
        let original = try #require(cache.items(for: first, language: .english).first)
        #expect(cache.items(for: first, language: .english).first === original)
        let translated = try #require(cache.items(for: first, language: .chinese).first)
        #expect(translated.title == AppUILanguage.chinese.text(.outlinePage(1)))
        #expect(translated.title != original.title)
        let second = makeDocument()
        let replaced = try #require(cache.items(for: second, language: .chinese).first)
        #expect(replaced.destination?.page?.document === second)
        second.outlineRoot = nil
        #expect(cache.items(for: second, language: .chinese).isEmpty)
    }

    @Test
    func switchingDocumentsWithIdenticalOutlinesReplacesDestinations() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let firstDocument = PDFDocument()
        let secondDocument = PDFDocument()
        firstDocument.insert(PDFPage(), at: 0)
        secondDocument.insert(PDFPage(), at: 0)
        let firstItem = item(for: firstDocument)
        let secondItem = item(for: secondDocument)
        let tabID = UUID()
        let coordinator = PDFOutlineView.Coordinator(
            items: [firstItem], tabID: tabID, documentID: ObjectIdentifier(firstDocument),
            appState: appState, language: .english
        )
        let outlineView = PDFOutlineKeyView()

        #expect(coordinator.updateItemsIfNeeded(
            [secondItem], tabID: tabID, documentID: ObjectIdentifier(secondDocument), language: .english, in: outlineView
        ))
        let displayedItem = coordinator.outlineView(outlineView, child: 0, ofItem: nil) as? PDFOutlineItem
        #expect(displayedItem?.destination?.page?.document === secondDocument)
        #expect(!coordinator.updateItemsIfNeeded(
            [item(for: secondDocument)], tabID: tabID, documentID: ObjectIdentifier(secondDocument),
            language: .english, in: outlineView
        ))
    }

    @Test
    func namedOutlineActionUsesNativeNavigationAndRecordsJumpHistory() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.insert(PDFPage(), at: 1)
        let root = PDFOutline()
        let child = PDFOutline()
        child.label = "Last page"
        child.action = PDFActionNamed(name: .lastPage)
        root.insertChild(child, at: 0)
        document.outlineRoot = root
        let item = try #require(PDFOutlineBuilder.items(for: document).first)
        #expect((item.action as? PDFActionNamed)?.name == .lastPage)
        #expect(item.destination == nil)

        let reader = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        reader.displayMode = .singlePage
        reader.document = document
        reader.layoutDocumentView()
        let originalSnapshot = try #require(reader.snapshot())
        appState.activeReaderController = reader

        #expect(item.activate(in: appState))
        #expect(reader.currentPage === document.page(at: 1))
        #expect(reader.session.history.back == [originalSnapshot])
    }

    @Test
    func outlineStateBelongsToItsTabAndSurvivesSidebarRecreation() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let firstDocument = PDFDocument()
        let secondDocument = PDFDocument()
        firstDocument.insert(PDFPage(), at: 0)
        secondDocument.insert(PDFPage(), at: 0)
        let firstTab = PDFTab(url: nil, document: firstDocument)
        let secondTab = PDFTab(url: nil, document: secondDocument)
        _ = appState.tabStore.openInNewTabs([firstTab, secondTab])
        let firstItems = tree(for: firstDocument)
        let secondItems = tree(for: secondDocument)
        let coordinator = PDFOutlineView.Coordinator(
            items: firstItems, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
            appState: appState, language: .english
        )
        let outlineView = makeOutlineView(coordinator: coordinator)
        coordinator.restoreState(in: outlineView)
        #expect(outlineView.isItemExpanded(firstItems[0]))
        outlineView.collapseItem(firstItems[0])
        #expect(!outlineView.isItemExpanded(firstItems[0]))
        outlineView.selectRowIndexes(IndexSet(integer: outlineView.row(forItem: firstItems[1])), byExtendingSelection: false)

        coordinator.updateItemsIfNeeded(
            secondItems, tabID: secondTab.id, documentID: ObjectIdentifier(secondDocument),
            language: .english, in: outlineView
        )
        #expect((outlineView.item(atRow: outlineView.selectedRow) as? PDFOutlineItem)?.id == "0")
        #expect(outlineView.isItemExpanded(secondItems[0]))
        let childRow = outlineView.row(forItem: secondItems[0].children[0])
        #expect(childRow >= 0)
        outlineView.selectRowIndexes(IndexSet(integer: childRow), byExtendingSelection: false)

        coordinator.updateItemsIfNeeded(
            firstItems, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
            language: .english, in: outlineView
        )
        #expect((outlineView.item(atRow: outlineView.selectedRow) as? PDFOutlineItem)?.id == "1")
        #expect(!outlineView.isItemExpanded(firstItems[0]))
        coordinator.saveState(in: outlineView)

        let recreated = PDFOutlineView.Coordinator(
            items: firstItems, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
            appState: appState, language: .english
        )
        let recreatedView = makeOutlineView(coordinator: recreated)
        recreated.restoreState(in: recreatedView)
        #expect((recreatedView.item(atRow: recreatedView.selectedRow) as? PDFOutlineItem)?.id == "1")
        #expect(!recreatedView.isItemExpanded(firstItems[0]))

        recreated.updateItemsIfNeeded(
            secondItems, tabID: firstTab.id, documentID: ObjectIdentifier(secondDocument),
            language: .english, in: recreatedView
        )
        #expect((recreatedView.item(atRow: recreatedView.selectedRow) as? PDFOutlineItem)?.id == "0")
    }

    enum Reload: CaseIterable {
        case recreation, tabSwitch, language
    }

    @Test(arguments: Reload.allCases)
    func hiddenExpandedDescendantsSurviveReload(reload: Reload) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let firstDocument = PDFDocument()
        let secondDocument = PDFDocument()
        firstDocument.insert(PDFPage(), at: 0)
        secondDocument.insert(PDFPage(), at: 0)
        let firstTab = PDFTab(url: nil, document: firstDocument)
        let secondTab = PDFTab(url: nil, document: secondDocument)
        _ = appState.tabStore.openInNewTabs([firstTab, secondTab])
        let items = nestedTree(for: firstDocument)
        var coordinator = PDFOutlineView.Coordinator(
            items: items, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
            appState: appState, language: .english
        )
        var outline = makeOutlineView(coordinator: coordinator)
        coordinator.restoreState(in: outline)
        outline.keyDown(with: keyEvent("z", keyCode: 6))
        outline.keyDown(with: keyEvent("R", keyCode: 15))
        outline.collapseItem(items[0])
        #expect(outline.expandedIDs == ["0.0", "0.0.0"])
        #expect(outline.foldLevel == 3)
        #expect(!outline.isItemExpanded(items[0].children[0]))

        switch reload {
        case .recreation:
            coordinator.saveState(in: outline)
            coordinator = PDFOutlineView.Coordinator(
                items: items, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
                appState: appState, language: .english
            )
            outline = makeOutlineView(coordinator: coordinator)
            coordinator.restoreState(in: outline)
        case .tabSwitch:
            coordinator.updateItemsIfNeeded(
                tree(for: secondDocument), tabID: secondTab.id, documentID: ObjectIdentifier(secondDocument),
                language: .english, in: outline
            )
            coordinator.updateItemsIfNeeded(
                items, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
                language: .english, in: outline
            )
        case .language:
            coordinator.updateItemsIfNeeded(
                items, tabID: firstTab.id, documentID: ObjectIdentifier(firstDocument),
                language: .chinese, in: outline
            )
        }

        withExtendedLifetime(coordinator) {
            #expect(!outline.isItemExpanded(items[0]))
            #expect(outline.expandedIDs == ["0.0", "0.0.0"])
            #expect(outline.foldLevel == 3)
            outline.expandItem(items[0])
            #expect(outline.isItemExpanded(items[0].children[0]))
            #expect(outline.isItemExpanded(items[0].children[0].children[0]))
        }
    }

    @Test
    func manuallyOpenedBranchDoesNotChangeSavedFoldLevel() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let tab = PDFTab(url: nil, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        let items = nestedTree(for: document)
        let coordinator = PDFOutlineView.Coordinator(
            items: items, tabID: tab.id, documentID: ObjectIdentifier(document),
            appState: appState, language: .english
        )
        let outline = makeOutlineView(coordinator: coordinator)
        coordinator.restoreState(in: outline)
        outline.keyDown(with: keyEvent("z", keyCode: 6))
        outline.keyDown(with: keyEvent("M", keyCode: 46))
        outline.keyDown(with: keyEvent("z", keyCode: 6))
        outline.keyDown(with: keyEvent("o", keyCode: 31))
        #expect(outline.foldLevel == 0)
        #expect(outline.expandedIDs == ["0"])
        coordinator.saveState(in: outline)

        let recreated = PDFOutlineView.Coordinator(
            items: items, tabID: tab.id, documentID: ObjectIdentifier(document),
            appState: appState, language: .english
        )
        let recreatedView = makeOutlineView(coordinator: recreated)
        recreated.restoreState(in: recreatedView)
        #expect(recreatedView.foldLevel == 0)
        #expect(recreatedView.expandedIDs == ["0"])
        #expect(recreatedView.isItemExpanded(items[0]))
        #expect(!recreatedView.isItemExpanded(items[0].children[0]))
    }

    @Test
    func logicalFoldSelectionSurvivesSidebarRecreation() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let tab = PDFTab(url: nil, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        let items = nestedTree(for: document)
        let coordinator = PDFOutlineView.Coordinator(
            items: items, tabID: tab.id, documentID: ObjectIdentifier(document),
            appState: appState, language: .english
        )
        let outline = makeOutlineView(coordinator: coordinator)
        coordinator.restoreState(in: outline)
        outline.keyDown(with: keyEvent("z", keyCode: 6))
        outline.keyDown(with: keyEvent("R", keyCode: 15))
        let leaf = items[0].children[0].children[0].children[0]
        outline.selectFoldItem(leaf)
        outline.keyDown(with: keyEvent("z", keyCode: 6))
        outline.keyDown(with: keyEvent("C", keyCode: 8))
        #expect((outline.item(atRow: outline.selectedRow) as? PDFOutlineItem)?.id == "0")
        #expect(outline.selectedFoldItem?.id == leaf.id)
        coordinator.saveState(in: outline)

        let recreated = PDFOutlineView.Coordinator(
            items: items, tabID: tab.id, documentID: ObjectIdentifier(document),
            appState: appState, language: .english
        )
        let recreatedView = makeOutlineView(coordinator: recreated)
        recreated.restoreState(in: recreatedView)
        #expect((recreatedView.item(atRow: recreatedView.selectedRow) as? PDFOutlineItem)?.id == "0")
        #expect(recreatedView.selectedFoldItem?.id == leaf.id)
    }

    @Test
    func outlineToggleKeyClosesSidebarAfterItReceivesFocus() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let root = PDFOutline()
        let chapter = PDFOutline()
        chapter.label = "Chapter"
        root.insertChild(chapter, at: 0)
        document.outlineRoot = root
        let tab = PDFTab(url: nil, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        let coordinator = PDFOutlineView.Coordinator(
            items: tree(for: document), tabID: tab.id, documentID: ObjectIdentifier(document),
            appState: appState, language: .english
        )
        let outlineView = makeOutlineView(coordinator: coordinator)
        let window = NSWindow(
            contentRect: outlineView.frame, styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = outlineView
        window.orderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        appState.readerWindow = window
        #expect(window.makeFirstResponder(nil))

        let event = keyEvent("t", keyCode: 17, window: window)
        #expect(appState.handleKeyEvent(event))
        #expect(appState.isOutlineVisible)
        #expect(window.makeFirstResponder(outlineView))
        #expect(!appState.handleKeyEvent(event))
        outlineView.keyDown(with: event)
        #expect(!appState.isOutlineVisible)
    }

    @Test
    func requestedOutlineFocusWaitsForAttachmentAndCancelsAfterDetachment() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let tab = PDFTab(url: nil, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        appState.isOutlineVisible = true
        appState.readingFocusGeneration = 1
        let outline = PDFOutlineKeyView(frame: NSRect(x: 0, y: 0, width: 256, height: 320))
        outline.appState = appState
        let field = NSTextField(frame: NSRect(x: 270, y: 20, width: 200, height: 24))
        let window = OutlineFocusWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 320),
                                        styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(field)
        window.orderFront(nil)
        appState.readerWindow = window
        defer {
            window.setKeyForTesting(false)
            window.contentView = nil
            window.close()
        }
        #expect(window.makeFirstResponder(field))

        outline.requestFocus(tabID: tab.id, documentID: ObjectIdentifier(document), generation: 1)
        await nextTestMainQueueTurn()
        var outlineIsFocused = window.firstResponder === outline
        #expect(!outlineIsFocused)
        window.contentView?.addSubview(outline)
        await nextTestMainQueueTurn()
        outlineIsFocused = window.firstResponder === outline
        #expect(!outlineIsFocused)
        window.setKeyForTesting(true)
        try await waitForTestCondition("Attached outline receives its requested focus") {
            window.firstResponder === outline
        }
        outlineIsFocused = window.firstResponder === outline
        #expect(outlineIsFocused)

        // A completed request must not reclaim focus on an unrelated view update.
        #expect(window.makeFirstResponder(field))
        await nextTestMainQueueTurn()
        outlineIsFocused = window.firstResponder === outline
        #expect(!outlineIsFocused)
        outline.requestFocus(tabID: tab.id, documentID: ObjectIdentifier(document), generation: 1)
        outline.removeFromSuperview()
        window.contentView?.addSubview(outline)
        await nextTestMainQueueTurn()
        outlineIsFocused = window.firstResponder === outline
        #expect(!outlineIsFocused)
    }

    enum FocusInterruption: CaseIterable {
        case close, tab, document, generation, tabSwitcher, conversationHistory, explanationHistory, sheet, otherWindow
        case textEditor, reader
    }

    @Test(arguments: FocusInterruption.allCases)
    func deferredOutlineFocusCannotOverrideANewerContext(interruption: FocusInterruption) async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let tab = PDFTab(url: nil, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        appState.isOutlineVisible = true
        appState.readingFocusGeneration = 1
        let outline = PDFOutlineKeyView(frame: NSRect(x: 0, y: 0, width: 256, height: 320))
        outline.appState = appState
        let field = NSTextField(frame: NSRect(x: 270, y: 20, width: 200, height: 24))
        let window = OutlineFocusWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 320),
                                        styleMask: .borderless, backing: .buffered, defer: false)
        let otherWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                   styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        otherWindow.isReleasedWhenClosed = false
        window.contentView?.addSubview(outline)
        window.contentView?.addSubview(field)
        window.orderFront(nil)
        window.setKeyForTesting(true)
        appState.readerWindow = window
        defer {
            if window.attachedSheet != nil {
                window.endSheet(otherWindow)
                otherWindow.orderOut(nil)
                let deadline = Date().addingTimeInterval(1)
                while window.attachedSheet != nil, Date() < deadline {
                    drainSheetEvents(before: deadline)
                }
            }
            window.setKeyForTesting(false)
            otherWindow.contentView = nil
            window.contentView = nil
            otherWindow.close()
            window.close()
        }
        #expect(window.makeFirstResponder(field))
        outline.requestFocus(tabID: tab.id, documentID: ObjectIdentifier(document), generation: 1)

        switch interruption {
        case .close: appState.isOutlineVisible = false
        case .tab: _ = appState.tabStore.openInNewTabs([PDFTab(url: nil, document: document)])
        case .document: appState.tabStore.replaceDocument(for: tab.id, with: PDFDocument())
        case .generation: appState.readingFocusGeneration += 1
        case .tabSwitcher: appState.presentReaderList(.tabs)
        case .conversationHistory: appState.presentReaderList(.conversationHistory)
        case .explanationHistory: appState.presentReaderList(.explanationHistory)
        case .sheet: window.beginSheet(otherWindow, completionHandler: nil)
        case .otherWindow:
            window.setKeyForTesting(false)
            otherWindow.orderFront(nil)
        case .textEditor:
            let editor = NSTextView(frame: NSRect(x: 270, y: 60, width: 200, height: 40))
            window.contentView?.addSubview(editor)
            #expect(window.makeFirstResponder(editor))
        case .reader:
            let reader = VellumPDFView(frame: NSRect(x: 270, y: 60, width: 200, height: 200))
            reader.document = document
            window.contentView?.addSubview(reader)
            #expect(window.makeFirstResponder(reader))
        }
        await nextTestMainQueueTurn()
        let outlineIsFocused = window.firstResponder === outline
        #expect(!outlineIsFocused)
    }

    @Test
    func emptyOutlineKeepsKeyboardFocusAndDoesNotNavigateThePDF() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        for index in 0..<2 {
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            document.insert(page, at: index)
        }
        let tab = PDFTab(url: nil, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        appState.isOutlineVisible = true
        appState.readingFocusGeneration = 1
        let host = NSHostingView(rootView: OutlineSidebar(tab: tab).environmentObject(appState))
        host.frame = NSRect(x: 0, y: 0, width: 256, height: 320)
        let reader = VellumPDFView(frame: NSRect(x: 256, y: 0, width: 400, height: 320))
        reader.appState = appState
        reader.document = document
        let window = OutlineFocusWindow(contentRect: NSRect(x: 0, y: 0, width: 656, height: 320),
                                        styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(reader)
        window.contentView?.addSubview(host)
        appState.readerWindow = window
        appState.activeReaderController = reader
        window.orderFront(nil)
        window.setKeyForTesting(true)
        defer {
            window.setKeyForTesting(false)
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        reader.layoutDocumentView()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        try await waitForTestCondition("Empty sidebar mounts and receives keyboard focus") {
            host.layoutSubtreeIfNeeded()
            return descendants(host).contains { view in
                view is PDFOutlineKeyView && window.firstResponder === view
            }
        }
        let outline = try #require(descendants(host).compactMap { $0 as? PDFOutlineKeyView }.first)
        var outlineIsFocused = window.firstResponder === outline
        #expect(outlineIsFocused)
        #expect(outline.numberOfRows == 0)
        let snapshot = reader.snapshot()
        for (key, code) in [("j", UInt16(38)), ("k", UInt16(40))] {
            let event = keyEvent(key, keyCode: code, window: window)
            #expect(!appState.handleKeyEvent(event))
            outline.keyDown(with: event)
        }
        outlineIsFocused = window.firstResponder === outline
        #expect(outlineIsFocused)
        #expect(reader.snapshot() == snapshot)
        outline.keyDown(with: keyEvent("t", keyCode: 17, window: window))
        #expect(!appState.isOutlineVisible)
    }

    @Test(arguments: [false, true])
    func movingBetweenVisibleOutlineRowsPreservesTopInset(longOutline: Bool) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        _ = NSApplication.shared
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let items = tree(for: document) + (longOutline ? (2..<30).map { index in
            PDFOutlineItem(
                id: "\(index)", title: "Chapter \(index + 1)",
                destination: PDFDestination(page: document.page(at: 0)!, at: .zero), pageIndex: 0, parent: nil
            )
        } : [])
        let coordinator = PDFOutlineView.Coordinator(
            items: items, tabID: UUID(), documentID: ObjectIdentifier(document),
            appState: appState, language: .english
        )
        let outlineView = makeOutlineView(coordinator: coordinator)
        outlineView.headerView = nil
        outlineView.intercellSpacing = NSSize(width: 0, height: 2)
        outlineView.rowHeight = 30
        outlineView.rowSizeStyle = .medium
        outlineView.style = .plain
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 256, height: 160))
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 10, left: 0, bottom: 12, right: 0)
        scrollView.documentView = outlineView
        coordinator.restoreState(in: outlineView)
        let window = NSWindow(
            contentRect: scrollView.frame, styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        window.orderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        scrollView.layoutSubtreeIfNeeded()
        #expect(window.makeFirstResponder(outlineView))
        let initialTop = scrollView.contentView.bounds.minY
        #expect(outlineView.visibleRect.contains(outlineView.rect(ofRow: 1)))

        outlineView.keyDown(with: keyEvent("j", keyCode: 38))
        #expect(outlineView.selectedRow == 1)
        outlineView.keyDown(with: keyEvent("k", keyCode: 40))
        #expect(outlineView.selectedRow == 0)
        #expect(scrollView.contentView.bounds.minY == initialTop)

        if longOutline {
            let lastRow = outlineView.numberOfRows - 1
            #expect(!outlineView.visibleRect.contains(outlineView.rect(ofRow: lastRow)))
            outlineView.selectRowIndexes(IndexSet(integer: lastRow - 1), byExtendingSelection: false)
            outlineView.keyDown(with: keyEvent("j", keyCode: 38))
            #expect(outlineView.selectedRow == lastRow)
            #expect(outlineView.visibleRect.contains(outlineView.rect(ofRow: lastRow)))
            #expect(scrollView.contentView.bounds.minY > initialTop)
        }
    }

    private func drainSheetEvents(before deadline: Date) {
        _ = RunLoop.main.run(mode: .default, before: deadline)
    }

    private func keyEvent(_ key: String, keyCode: UInt16, window: NSWindow? = nil) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window?.windowNumber ?? 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode
        )!
    }

    private func makeOutlineView(coordinator: PDFOutlineView.Coordinator) -> PDFOutlineKeyView {
        let outlineView = PDFOutlineKeyView(frame: NSRect(x: 0, y: 0, width: 280, height: 400))
        outlineView.appState = coordinator.appState
        let column = NSTableColumn(identifier: PDFOutlineView.Coordinator.columnIdentifier)
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.dataSource = coordinator
        outlineView.delegate = coordinator
        outlineView.reloadData()
        return outlineView
    }

    private func tree(for document: PDFDocument) -> [PDFOutlineItem] {
        let parent = item(for: document)
        parent.children = [PDFOutlineItem(
            id: "0.0", title: "Child", destination: parent.destination, pageIndex: 0, parent: parent
        )]
        let second = PDFOutlineItem(id: "1", title: "Chapter 2", destination: parent.destination, pageIndex: 0, parent: nil)
        return [parent, second]
    }

    private func nestedTree(for document: PDFDocument) -> [PDFOutlineItem] {
        let items = tree(for: document)
        let child = items[0].children[0]
        let grandchild = PDFOutlineItem(
            id: "0.0.0", title: "Grandchild", destination: child.destination, pageIndex: 0, parent: child
        )
        grandchild.children = [PDFOutlineItem(
            id: "0.0.0.0", title: "Leaf", destination: child.destination, pageIndex: 0, parent: grandchild
        )]
        child.children = [grandchild]
        return items
    }

    private func item(for document: PDFDocument) -> PDFOutlineItem {
        PDFOutlineItem(
            id: "0",
            title: "Chapter 1",
            destination: PDFDestination(page: document.page(at: 0)!, at: .zero),
            pageIndex: 0,
            parent: nil
        )
    }
}

// The test runner does not activate a WindowServer app; responder transitions still use AppKit.
@MainActor
private final class OutlineFocusWindow: NSWindow {
    private var testKeyWindow = false
    override var isKeyWindow: Bool { testKeyWindow }

    func setKeyForTesting(_ isKey: Bool) {
        guard testKeyWindow != isKey else { return }
        testKeyWindow = isKey
        NotificationCenter.default.post(
            name: isKey ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: self
        )
    }
}
