import SwiftUI

/// SwiftUI's `State` property wrapper under another name.
///
/// In the macOS 27 SDK, writing `@State` picks a macro whose plugin ships only with Xcode.
/// This alias picks the property wrapper instead, so Apple's Command Line Tools are enough to build Glancer.
typealias ViewState<Value> = SwiftUI.State<Value>
