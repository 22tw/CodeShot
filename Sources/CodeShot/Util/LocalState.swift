import SwiftUI

/// Substitui `@State`: no SDK só com Command Line Tools o `@State` é macro e o plugin SwiftUIMacros não existe.
/// Armazena o valor num `StateObject`, com a mesma semântica de identidade da view.
@propertyWrapper
struct Local<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ v: Value) { value = v }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) { _box = StateObject(wrappedValue: Box(wrappedValue)) }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> { $box.value }
}
