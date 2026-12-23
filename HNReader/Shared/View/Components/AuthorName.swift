import SwiftUI

struct AuthorName: View {
    let item: Item
    var fallback = "unknown"
    var isSelected = false
    var isSavedComment = false

    @Environment(AppState.self) private var appState
    @State private var highlightedID: Int?

    var body: some View {
        let isNew = highlightedID == item.id
        let name = Text(item.by ?? fallback)
        // Keep the list's white foreground on the macOS selection background.
        let styledName = isNew && !isSelected ? name.foregroundStyle(Color.newAccount) : name
        let label = isSavedComment ? Text("Comment by \(styledName)") : styledName

        label
            .accessibilityValue(isNew ? "New account when posted" : "")
            .task(id: item) {
                let highlight = await appState.isNewAuthor(item)
                guard !Task.isCancelled else { return }
                highlightedID = highlight ? item.id : nil
            }
    }
}
