import FirebaseAppCheck
import FirebaseCore

final class WickedRecipeAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG
        // Debug builds use a registered App Check debug token on both simulator and device.
        return AppCheckDebugProvider(app: app)
        #else
        // Release builds use Apple attestation; debug credentials are never compiled in.
        if #available(iOS 14.0, *) {
            return AppAttestProvider(app: app)
        }
        return DeviceCheckProvider(app: app)
        #endif
    }
}
