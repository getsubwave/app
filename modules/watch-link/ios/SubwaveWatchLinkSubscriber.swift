import ExpoModulesCore
import Foundation

// Starts the watch link as the app launches. The link itself is
// targets/watch/_shared/SubwaveWatchLink.swift, in the app target, where it can
// call the App Intents bridge; this pod cannot import that, so it is reached
// by its Objective-C name, matched by STRING. Change one side, change both.
//
// At launch, not when JS first asks: the Apple Watch app can launch SUB/WAVE
// into the background to deliver a message, and WatchConnectivity hands it
// over only once the session has a delegate.
public class SubwaveWatchLinkSubscriber: ExpoAppDelegateSubscriber {
  public func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    if let link: AnyClass = NSClassFromString("SubwaveWatchLink") {
      _ = (link as AnyObject).perform(NSSelectorFromString("start"))
    }
    return true
  }
}
