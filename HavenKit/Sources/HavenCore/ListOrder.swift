extension Array {
    // The items in the order of `ids`. An item that is not in `ids` comes after them, in the order
    // of before. An id with no item does nothing.
    public func inOrder<ID: Hashable>(of ids: [ID], by id: (Element) -> ID) -> [Element] {
        let places = Dictionary(ids.enumerated().map { ($1, $0) }) { first, _ in first }
        return enumerated()
            .map { (item: $1, place: places[id($1)] ?? ids.count + $0) }
            .sorted { $0.place < $1.place }
            .map(\.item)
    }
}

extension Array where Element: Equatable {
    // The list with `item` directly before `next`. With no `next`, and when `next` is not in the
    // list, the item goes to the end.
    public func moving(_ item: Element, before next: Element?) -> [Element] {
        guard contains(item), item != next else {
            return self
        }
        var list = filter { $0 != item }
        list.insert(item, at: next.flatMap { list.firstIndex(of: $0) } ?? list.count)
        return list
    }
}
