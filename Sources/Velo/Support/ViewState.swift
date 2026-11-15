import SwiftUI

/// Thin wrapper over SwiftUI's `State` storage.
///
/// Recent SDKs declare `@State` as a macro whose plugin ships only with full
/// Xcode, so `@State` fails to compile with the Command Line Tools alone. This
/// wrapper uses the underlying `State<Value>` struct directly (SwiftUI discovers
/// nested `DynamicProperty` storage), so the project builds with either toolchain.
/// Semantics are identical to `@State`.
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    private let storage: State<Value>

    init(wrappedValue: Value) {
        storage = State(initialValue: wrappedValue)
    }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> { storage.projectedValue }
}
