import SwiftUI

struct PDFQuickOpenOverlay: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.appUILanguage) private var language
    @ObservedObject var search: PDFQuickOpenSearch

    private var status: PickerStatus? {
        switch search.failure {
        case .fzfMissing: return PickerStatus(text: language.text(.fzfRequired), kind: .error)
        case .indexUnavailable: return PickerStatus(text: language.text(.pdfIndexUnavailable), kind: .error)
        case .matchingFailed(let reason): return PickerStatus(text: language.text(.pdfSearchFailed(reason)), kind: .error)
        case nil:
            if search.hasFolderAccessFailure {
                return PickerStatus(text: language.text(.pdfFolderAccessUnavailable), kind: .warning)
            }
            return search.isLoading ? PickerStatus(text: language.text(.loadingPDFFiles)) : nil
        }
    }

    var body: some View {
        ReaderPicker(.quickOpen, query: $search.query, items: search.results, id: \.self,
                     status: status, isUpdating: search.isSearching, accept: appState.openPDFQuickOpenResult) { url, selected in
            ListResultLabel(title: url.lastPathComponent, detail: url.pickerDirectory,
                            isSelected: selected, detailTruncation: .middle)
                .padding(.horizontal, 12)
                .help(url.path)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(url.lastPathComponent)
                .accessibilityValue(url.deletingLastPathComponent().path)
        }
    }
}
