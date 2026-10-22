import Foundation

// A placeholder. swift-astro plans an `AppSite` (in a separate swift-astro-apple package)
// that builds these pages from your app's own declaration, asset catalog and String
// Catalogs: `let site = AppSite(.main, theme: .clean(accent: .assetCatalog("AccentColor")))`.
// Until it ships, this template is ordinary pages filled from the values below.

/// What the pages say about the app. Fill these in.
enum AppInfo {
    static let name = "{{SiteName}}"
    static let tagline = "Say what your app does in one sentence."
    static let description = "\(name) is an app for iPhone and Mac. Describe who it is for and what it does better."
    /// Your App Store link, such as https://apps.apple.com/app/id1234567890.
    static let appStoreURL = "https://apps.apple.com/"
    static let supportEmail = "support@example.com"
    static let features = [
        ("Quick", "Opens instantly and gets out of your way."),
        ("Private", "Your data stays on your device and in your iCloud."),
        ("Everywhere", "The same app on iPhone, iPad and Mac."),
    ]
    /// Shown on the privacy page and sent as `Last-Modified`. Change it when you edit the policy.
    static let privacyUpdated = Date(timeIntervalSince1970: 1_792_540_800) // 2026-10-21
}
