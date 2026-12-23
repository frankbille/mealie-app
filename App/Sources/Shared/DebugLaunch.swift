import Foundation

/// DEBUG-only launch argument `-screen <name>` to reach a screen without tapping.
/// Names: recipes, favorites, cookbooks, cookbook, search, filters, settings, signin, signin-methods.
enum DebugLaunch {
    static let screen: String? = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "screen")
        #else
        nil
        #endif
    }()
}
