import SwiftUI

struct ShortcutGroupCard: View {
    let group: ShortcutGroup

    var body: some View {
        SettingsPanel(title: group.title, systemImage: group.systemImage) {
            VStack(spacing: 0) {
                ForEach(group.items) { item in
                    ShortcutRow(item: item)

                    if item.id != group.items.last?.id {
                        VellumDivider(axis: .horizontal)
                            .opacity(0.35)
                    }
                }
            }
        }
    }
}
