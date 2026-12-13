import SwiftUI

/// A vertical scroll view that's only as tall as its content, so the popover
/// can shrink to fit short lists. It still scrolls when the content is taller
/// than the space it's given.
struct FitScrollView<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content.background(GeometryReader { g in
                Color.clear.preference(key: ContentHeight.self, value: g.size.height)
            })
        }
        .onPreferenceChange(ContentHeight.self) { height = $0 }
        // Ideal height is the content's (the popover sizes to it); given less, it scrolls.
        .frame(minHeight: 0, idealHeight: height, maxHeight: height)
    }
}

private struct ContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
