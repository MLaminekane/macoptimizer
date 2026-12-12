import SwiftUI
import Combine

/// Drop-in replacement for `@State` (the `@State` macro plugin ships only with Xcode,
/// not with the Command Line Tools). Backed by `@StateObject`, so it keeps identity per view.
@propertyWrapper
struct Local<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ v: Value) { value = v }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: Box(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> { $box.value }
}
