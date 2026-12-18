import SwiftUI
import Combine

/// Drop-in replacement for SwiftUI's `@State`.
///
/// In the macOS 26+ SDK, `@State` is a macro whose implementation plugin
/// (SwiftUIMacros) ships only with Xcode, not with the Command Line Tools.
/// Building with CLT alone therefore fails on every `@State`. This wrapper
/// provides the same API (wrapped value, `$` binding, `initialValue:`)
/// using `@StateObject`, which is not a macro and builds with CLT.
@propertyWrapper
struct PawState<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: Box(wrappedValue))
    }

    init(initialValue: Value) {
        self.init(wrappedValue: initialValue)
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(
            get: { box.value },
            set: { box.value = $0 }
        )
    }
}
