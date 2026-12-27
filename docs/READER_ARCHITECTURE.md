# Reader state and ownership

Vellum separates tab identity, live PDF attachments and native views. Selecting a tab and granting its view keyboard focus happen at different times.

| Question | Where to look |
| --- | --- |
| Which file and position belong to a tab? | [TabStore](../Sources/VellumCore/Stores/TabStore.swift) owns selection and tab order. Each [PDFTab](../Sources/VellumCore/Reader/PDFTab.swift) has a stable ID, canonical path, reading snapshot and shared [DocumentBuffer](../Sources/VellumCore/Reader/DocumentBuffer.swift). |
| Which native reader handles a command now? | [AppState](../Sources/VellumCore/Stores/AppState+Reader.swift) holds a weak reference to the active reader. The [SwiftUI bridge](../Sources/VellumCore/Views/Reader/ReaderHost.swift) registers the view for the selected tab. |
| Who can move the viewport or take focus? | [Viewport restoration](../Sources/VellumCore/PDF/View/ViewportController+Restoration.swift) gives newer actions priority over delayed alignment. [Reader focus](../Sources/VellumCore/Reader/ReaderFocus.swift) checks tab, document, window, generation and responder ownership. |
| Which state survives a tab switch? | [ReaderSession](../Sources/VellumCore/Reader/ReaderSession.swift) keeps jump history and a value checkpoint for viewport, selection and search. The renderer is a weak reference. A background [AI request](../Sources/VellumCore/PDF/View/VellumPDFView+AIRequests.swift) stays with its reader until completion or explicit close. |
| What changes the PDF? | The document’s [annotation engine](../Sources/VellumCore/PDF/Highlighting/AnnotationEngine.swift) groups edits and their inverses, invalidates affected pages in the [index](../Sources/VellumCore/PDF/Highlighting/AnnotationIndex.swift), and schedules persistence. The PDF remains authoritative. Cold eviction drops undo history and indexed values. |
| What orders and selects text? | [PageLayoutEngine](../Sources/VellumCore/PDF/Geometry/PageLayoutEngine.swift) builds bounded, page-local [layout snapshots](../Sources/VellumCore/PDF/Geometry/PageLayout.swift) for keyboard and pointer selection, copy, word hints and reference crops. Reading order uses page coordinates. Visual motions use the display projection. |
| What owns a search list? | [ReaderPicker](../Sources/VellumCore/Views/Reader/ReaderPicker.swift) tracks the candidate by ID separately from the active document and selection. [AppState](../Sources/VellumCore/Stores/AppState.swift) owns the presentation generation, origin and load cancellation. The picker can preview a page without sending a navigation command. |

## Follow a file from Finder

1. AppKit and SwiftUI deliver file URLs to [OpenURLRelay](../Sources/VellumCore/App/OpenURLRelay.swift). It buffers early deliveries and suppresses duplicates. The application binds the relay when its state is ready.
2. [AppState's tab operations](../Sources/VellumCore/Stores/AppState+Tabs.swift) reuse an existing tab or ask the loader for a document, update the selection, and persist the session.
3. [DocumentPool](../Sources/VellumCore/Reader/DocumentPool.swift) keeps the active and most recently visited readers available. A memory warning removes the latter exemption. [ReaderStack](../Sources/VellumCore/Views/Reader/ReaderStack.swift) only hosts attached documents. A writer with unsaved changes, a changed or unavailable file, encryption, an editor or an active task can prevent eviction. A selection that cannot be reconstructed also keeps its document.
4. [The lifecycle boundary](../Sources/VellumCore/PDF/View/VellumPDFView+Lifecycle.swift) detaches the renderer after taking a checkpoint. [Selection](../Sources/VellumCore/PDF/Selection/SelectionController.swift) and [search](../Sources/VellumCore/PDF/View/SearchSession.swift) keep page indexes and text ranges rather than PDFKit pages. The [cold preview source](../Sources/VellumCore/Reader/ColdPDFSource.swift) draws from the checked, already-open file descriptor. Activating the tab loads the PDF and compares its revision before restoring content-dependent state.
5. Closing or reloading a document saves its position and protects pending annotation writes before detaching the native renderer. Background analysis can outlive a SwiftUI view, so the renderer drops its document at the close boundary instead of relying on deallocation.

## Follow a key

[KeyboardController](../Sources/VellumCore/Stores/KeyboardController.swift) first checks the reader window, sheets and modal presentations. The [interaction stack](../Sources/VellumCore/Input/ReaderInteractionStack.swift) derives the current layers from the responder and controllers. Native input and overlays see the original key; reader mappings run only after labels, reference previews, the gallery and outline have had their turn. A command prefix, selection or search can consume Escape before normal commands. A held key or [Tab gesture](../Sources/VellumCore/Input/TabOverviewGesture.swift) carries its original window, responder, document, reader and interaction modes. Only an intentional transition can move that gesture to another responder.

## Follow a late callback

Suppose a file changes on disk and Vellum reloads it in the same tab. The tab keeps its ID and receives a different `PDFDocument`. A snapshot queued by the old view may arrive after the reload. The bridge checks both the tab ID and document identity before saving, so the new document keeps its own position. [Reader lifecycle tests](../Tests/VellumTests/PDF/PDFReaderLifecycleTests.swift)

Two other changes can happen without replacing the document. A user can scroll while PDFKit is still aligning a previous jump, or move focus while a list is closing. The newer action wins in each case. The [navigation interruption tests](../Tests/VellumTests/PDF/PDFNavigationInterruptionTests.swift) and [focus tests](../Tests/VellumTests/Stores/ReaderFocusTests.swift) exercise these independently.
