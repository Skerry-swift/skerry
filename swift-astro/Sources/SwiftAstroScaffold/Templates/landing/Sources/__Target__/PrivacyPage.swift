import Foundation
import SwiftAstro

struct PrivacyPage: PrerenderedPage {
    /// Shown on the page and sent as `Last-Modified`. Change it when you edit the policy.
    static let updated = Date(timeIntervalSince1970: 1_792_540_800) // 2026-10-21

    var meta: PageMeta {
        PageMeta(
            title: "Privacy",
            description: "{{SiteName}} sets no cookies, runs no scripts and uses no analytics.",
            lastModified: Self.updated
        )
        .breadcrumbs()
    }

    var content: some HTML {
        Article {
            Breadcrumbs()
            Heading("Privacy")
            p(.class("muted")) {
                "Last updated "
                Time(Self.updated)
            }
            Section {
                Heading("What this site collects")
                p { "Nothing. The site is static HTML and CSS. It sets no cookies, runs no JavaScript and uses no analytics." }
            }
            Section {
                Heading("Hosting logs")
                p { "The hosting provider may keep standard request logs, such as IP address, time and requested address, for security." }
            }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.privacy] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> PrivacyPage { PrivacyPage() }
}
