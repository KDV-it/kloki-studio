import Foundation

/// UI state of the sound selection screen: which part is being edited,
/// the category and page shown, the search text and the favorites.
final class SoundBrowser: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case sounds = "Sounds"
        case midi = "MIDI"
        var id: String { rawValue }
    }

    @Published var page = Page.sounds
    /// The part that a tap on a sound assigns to.
    @Published var selectedPart = KeyboardPart.upper1
    /// The part whose velocity/key range popover is open.
    @Published var settingsPart: KeyboardPart?
    @Published var category = SoundCategory.piano {
        didSet { if category != oldValue { resetPosition() } }
    }
    @Published var query = "" {
        didSet { if query != oldValue { resetPosition() } }
    }
    @Published var pageIndex = 0
    /// Position of the keyboard-navigation cursor in the filtered list.
    @Published var highlight: Int?
    @Published private(set) var favorites: Set<String>

    private let defaults: UserDefaults
    private static let favoritesKey = "favoriteSounds"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
    }

    func visibleItems(from items: [SoundItem]) -> [SoundItem] {
        SoundLibrary.filter(items, category: category, query: query, favorites: favorites)
    }

    func isFavorite(_ item: SoundItem) -> Bool { favorites.contains(item.id) }

    func toggleFavorite(_ item: SoundItem) {
        if favorites.contains(item.id) {
            favorites.remove(item.id)
        } else {
            favorites.insert(item.id)
        }
        defaults.set(Array(favorites).sorted(), forKey: Self.favoritesKey)
    }

    /// Selects a part and shows the category and page of the sound it plays.
    func select(_ part: KeyboardPart, playing item: SoundItem?, in items: [SoundItem]) {
        selectedPart = part
        guard let item else { return }
        query = ""
        category = item.category
        let visible = visibleItems(from: items)
        if let index = visible.firstIndex(of: item) {
            pageIndex = index / Paging.pageSize
            highlight = index
        }
    }

    /// Moves the keyboard cursor by columns (`dx`) and rows (`dy`) through the
    /// grid, turning pages at the edges.
    func moveHighlight(dx: Int, dy: Int, itemCount: Int) {
        guard itemCount > 0 else { return }
        let current = highlight ?? pageIndex * Paging.pageSize
        let next = min(max(current + dx + dy * Paging.columns, 0), itemCount - 1)
        highlight = next
        pageIndex = next / Paging.pageSize
    }

    func showPage(_ index: Int, itemCount: Int) {
        pageIndex = min(max(index, 0), Paging.pageCount(itemCount) - 1)
        highlight = nil
    }

    private func resetPosition() {
        pageIndex = 0
        highlight = nil
    }
}
