#if DELOS_XBOX
import Foundation

/// The fixed values of the XBOX streaming service, as DELOS for Android has them (XboxConstants.kt), from the specification DELOS is written
/// after (2026-12-27; its section numbers are in brackets). The client id, the scopes, the declared identity and the control channel's access
/// key are those of Microsoft's web client: interoperability needs them, and they are the first thing to update when Microsoft changes the
/// service.
enum XboxConstants {
    // Sign-in (2.1)
    static let clientID = "1f907974-e22b-4810-a9de-d9647380c97e"
    static let scope = "xboxlive.signin openid profile offline_access"
    static let transferScope = "service::http://Passport.NET/purpose::PURPOSE_XBOX_CLOUD_CONSOLE_TRANSFER_TOKEN"
    static let streamingClient = "XboxComBrowser"

    // Addresses (2.2, 4.1, 4.4)
    static let deviceCodeURL = "https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode"
    static let tokenURL = "https://login.microsoftonline.com/consumers/oauth2/v2.0/token"
    static let userTokenURL = "https://user.auth.xboxlive.com/user/authenticate"
    static let xstsURL = "https://xsts.auth.xboxlive.com/xsts/authorize"
    static let transferTokenURL = "https://login.live.com/oauth20_token.srf"
    static let deviceListURL = "https://xccs.xboxlive.com/lists/devices?queryCurrentDevice=false&includeStorageDevices=true"

    #if DELOS_XBOX_CLOUD
    // The public catalogue (4.3), without an account: names, publisher and two pictures. The full set (RemoteHighSapphire0) takes 10 to 20 s
    // for 100 products or is given up, this one about 1 s (measured 2026-12-28)
    static func catalogURL(market: String, locale: String, hydration: String) -> String {
        "https://catalog.gamepass.com/v3/products?market=\(market)&language=\(locale)&hydration=\(hydration)"
    }
    static var catalogHeaders: [String: String] {
        ["ms-cv": "\(UUID().uuidString.lowercased().replacing("-", with: "").prefix(22)).0", "calling-app-name": "Xbox Cloud Gaming Web",
         "calling-app-version": "26.1.97"]
    }

    /// The Store's relying party, for the plan's play time (4.3).
    static let storeParty = "http://mp.microsoft.com/"
    #endif

    // Commands to a console (4.2)
    static let commandsURL = "https://xccs.xboxlive.com/commands"
    #if DELOS_XBOX_CLOUD
    static let installedURL = "https://xccs.xboxlive.com/lists/installedApps"
    #endif
    static let commandHeaders = ["x-xbl-contract-version": "4", "skillplatform": "RemoteManagement", "x-xbl-client-name": "XboxApp",
                                 "x-xbl-client-type": "UWA", "x-xbl-client-version": "39.39.22001.0"]

    /// The signed-in player's own profile (4.4).
    static let profileURL = "https://profile.xboxlive.com/users/me/profile/settings?settings=GameDisplayPicRaw,Gamerscore,Gamertag,GameDisplayName"

    /// His own name for himself, asked for alone: Microsoft does not document this setting, and a refusal must not cost him the rest.
    static let profileNameURL = "https://profile.xboxlive.com/users/me/profile/settings?settings=RealName"

    // Relying parties (2.2): the slash is part of the first, and missing from the second
    static let streamingParty = "http://gssv.xboxlive.com/"
    static let webParty = "http://xboxlive.com"

    /// The key of the first message on the control channel (8.2).
    static let controlAccessKey = "4BDB3609-C1F1-4195-9B37-FEFF45DA8B8E"
}

/// The device DELOS declares to the service (3): `os` selects the service's quality tier and is sent in two places that must agree. The
/// owner's decision is ``windows``; ``android`` exists for the comparison the first console test asks for (3.3).
enum XboxIdentity: Sendable {
    case windows, android

    var os: String { self == .windows ? "windows" : "android" }
    var bitsPerSecond: Int { self == .windows ? 20_000_000 : 10_000_000 }

    /// The value of the `X-MS-Device-Info` header (3.2).
    var deviceInfo: String { self == .windows ? Self.windowsInfo : Self.androidInfo }

    private static let windowsInfo = info("windows"), androidInfo = info("android")

    private static func info(_ os: String) -> String {
        let info: JsonObject = [
            "appInfo": ["env": [
                "clientAppId": "www.xbox.com", "clientAppType": "browser", "clientAppVersion": "26.1.97", "clientSdkVersion": "10.3.7",
                "httpEnvironment": "prod", "sdkInstallId": ""]],
            "dev": [
                "hw": ["make": "Microsoft", "model": "unknown", "sdktype": "web"],
                "os": ["name": .text(os), "ver": "22631.2715", "platform": "desktop"],
                "displayInfo": [
                    "dimensions": ["widthInPixels": 1920, "heightInPixels": 1080],
                    "pixelDensity": ["dpiX": 1, "dpiY": 1]],
                "browser": ["browserName": "chrome", "browserVersion": "143.0.0.0"]]]
        return info.description
    }
}
#endif
