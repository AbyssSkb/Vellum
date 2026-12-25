# Reader state and ownership

Vellum creates a native PDF reader the first time a tab is selected. Selecting a tab and giving its reader keyboard focus happen at different times.

| Question | Where to look |
| --- | --- |
| Which file is selected, and what position should it reopen at? | [TabStore](../Sources/VellumCore/Stores/TabStore.swift) holds the selected tab ID. Each [PDFTab](../Sources/VellumCore/Reader/PDFTab.swift) holds its document and last snapshot. |
| Which native reader handles a command now? | [AppState](../Sources/VellumCore/Stores/AppState+Reader.swift) holds a weak reference to the active reader. The [SwiftUI bridge](../Sources/VellumCore/Views/Reader/PDFReader.swift) registers the view for the selected tab. |
| Who can move the viewport or take keyboard focus? | [Reader position](../Sources/VellumCore/PDF/View/VellumPDFView+ReaderState.swift) invalidates delayed navigation when a newer action takes over. [Window focus](../Sources/VellumCore/Stores/AppState+Reader.swift) checks the originating tab, document, window, focus generation and responder before applying a queued request. |
| Which state survives a tab switch? | [Reader lifecycle](../Sources/VellumCore/PDF/View/VellumPDFView+Lifecycle.swift) defines what happens on document replacement, suspension, close and teardown. The [AI request](../Sources/VellumCore/PDF/View/VellumPDFView+AIRequests.swift) belongs to its reader and can finish in a background tab. Closing that document cancels the request. |

## Follow a file from Finder

1. AppKit and SwiftUI deliver file URLs to [OpenURLRelay](../Sources/VellumCore/App/OpenURLRelay.swift). It buffers early deliveries and suppresses duplicates. The application binds the relay when its state is ready.
2. [AppState's tab operations](../Sources/VellumCore/Stores/AppState+Tabs.swift) reuse an existing tab or ask the loader for a document, update the selection, and persist the session.
3. [ReaderStack](../Sources/VellumCore/Views/Reader/ReaderStack.swift) shows the selected reader. The previous reader stays ready for a quick switch back unless macOS signals memory pressure. Inactive tabs can release their rendering surfaces without reopening the file or losing their reading position, text selection or search match. A focused search field, gallery, password prompt or AI interaction keeps its document attached. An unfinished search pauses while the reader is detached and resumes when selected.
4. Closing or reloading a document saves its position and protects pending annotation writes before detaching the native renderer. Background analysis can outlive a SwiftUI view, so the renderer drops its document at the close boundary instead of relying on deallocation.

## Follow a late callback

Suppose a file changes on disk and Vellum reloads it in the same tab. The tab keeps its ID and receives a different `PDFDocument`. A snapshot queued by the old view may arrive after the reload. The bridge checks both the tab ID and document identity before saving, so the new document keeps its own position. [Reader lifecycle tests](../Tests/VellumTests/PDF/PDFReaderLifecycleTests.swift)

Two other changes can happen without replacing the document. A user can scroll while PDFKit is still aligning a previous jump, or move focus while a list is closing. The newer action wins in each case. The [navigation interruption tests](../Tests/VellumTests/PDF/PDFNavigationInterruptionTests.swift) and [focus tests](../Tests/VellumTests/Stores/ReaderFocusTests.swift) exercise these independently.
