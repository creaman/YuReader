import SwiftUI

@MainActor final class DiscoverySession {
    let translations = AbstractTranslations()
    let home = DiscoveryHome()
    lazy var search = DiscoveryModel(home:home)
    let references = DiscoveryModel()
    let shelf = TopicShelf()
}

extension Reader {
    func showDiscovery(reference: String? = nil, cached: ArxivPaper? = nil, following: Bool = false) {
        guard infoDraft == nil, !switching else { return }
        if !discovering {
            remember()
            sourceView.citationPopover?.close()
            second.citationPopover?.close()
            sourceView.highlights.dismiss()
            second.highlights.dismiss()
            libraryColumns = columns
            columns = .all
            discovering = true
        }
        if reference == nil {
            inspectingReference = false
            if following {
                if discovery.shelf.scope == .search { discovery.shelf.choose(.following) }
            } else {
                discovery.shelf.choose(.search)
                discovery.shelf.focus += 1
            }
        }
        if let reference {
            let query = reference.trimmingCharacters(in:.whitespacesAndNewlines)
            let model = discovery.references
            model.input = query
            model.field = IdentifierKind.doi.value(query) == nil ? .title : .all
            model.order = .relevance
            discovery.shelf.choose(.search)
            inspectingReference = true
            let request = ArxivQuery(text:query,field:model.field)
            if let cached, cached.id == query {
                model.cancelSearch()
                model.submitted = request
                model.results = [cached]
                model.total = 1
                model.next = 1
                model.selected = cached.id
            } else {
                model.search(request)
            }
        }
    }

    func returnToLibrary() {
        guard discovering else { return }
        discovering = false
        inspectingReference = false
        columns = libraryColumns
        scheduleLayout()
    }
}
