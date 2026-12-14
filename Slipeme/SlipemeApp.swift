import SwiftUI

@main
struct SlipemeApp: App {
    @State private var viewModel = iOSDeckViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
        }
    }
}
