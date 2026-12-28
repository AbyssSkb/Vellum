public enum PDFOpenMode: String, CaseIterable {
    case currentTab, newTabs

    func title(language: AppUILanguage) -> String {
        language.text(self == .currentTab ? .currentTab : .newTabs)
    }
}
