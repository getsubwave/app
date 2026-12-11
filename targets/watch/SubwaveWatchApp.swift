import SwiftUI

@main
struct SubwaveWatchApp: App {
  @State private var model = WatchModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .task {
          model.start()
          #if DEBUG
            // A simulator has nothing to tap it with from a script, so a debug
            // build can be launched straight into playing (docs/TESTING.md):
            //   xcrun simctl launch <watch> com.getsubwave.app.watchkitapp \
            //     -subwave.watch.output watch -subwaveAutoplay
            if ProcessInfo.processInfo.arguments.contains("-subwaveAutoplay") {
              model.togglePlay()
            }
          #endif
        }
    }
    .onChange(of: scenePhase, initial: true) { _, phase in
      model.scene(active: phase == .active)
    }
  }
}
