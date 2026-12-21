/// Colours the user keeps beside the palette, in the order they were saved.
public enum SavedColors {
    public static let limit = 18

    /// Adds the colour, opaque, at the end; a colour already there stays where it is. A full list drops its oldest.
    public static func adding(_ color: RGBAColor, to list: [RGBAColor]) -> [RGBAColor] {
        let opaque = color.withAlpha(1)
        guard !list.contains(where: { $0.isClose(to: opaque) }) else { return list }
        return Array((list + [opaque]).suffix(limit))
    }

    public static func removing(_ color: RGBAColor, from list: [RGBAColor]) -> [RGBAColor] {
        list.filter { !$0.isClose(to: color) }
    }

    public static func contains(_ color: RGBAColor, in list: [RGBAColor]) -> Bool {
        list.contains { $0.isClose(to: color) }
    }
}
