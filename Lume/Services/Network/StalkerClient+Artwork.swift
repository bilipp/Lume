//
//  StalkerClient+Artwork.swift
//  Lume
//
//  Portals name their pictures relative to themselves: `screenshot_uri` is a
//  path on the portal host and `logo` a bare file name in the portal's logo
//  folder. The views load what the catalog stores with `URL(string:)`, so both
//  become absolute URLs before they leave the client.
//

import Foundation

extension StalkerClient {
    /// The absolute URL of a `screenshot_uri`, or `nil` when the portal sent none.
    nonisolated static func screenshotURL(_ value: String?, endpoint: URL) -> String? {
        artworkURL(value, folder: "", endpoint: endpoint)
    }

    /// The absolute URL of a channel `logo`, or `nil` when the portal sent none.
    nonisolated static func logoURL(_ value: String?, endpoint: URL) -> String? {
        artworkURL(value, folder: "misc/logos/320/", endpoint: endpoint)
    }

    /// Full URLs pass through untouched, paths resolve against the portal, and a
    /// bare file name is looked up in `folder` below the portal's base.
    private nonisolated static func artworkURL(_ value: String?, folder: String, endpoint: URL) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if URL(string: value)?.scheme != nil { return value }
        let base = portalBase(of: endpoint)
        let relative = value.contains("/") ? value : folder + value
        return URL(string: relative, relativeTo: base)?.absoluteString ?? value
    }

    /// The folder the portal is installed in: the endpoint without its
    /// `portal.php` or `server/load.php`. Taken from the endpoint that answered
    /// the handshake, because the pasted URL can be a redirector on another host
    /// or lack the `/stalker_portal/` path.
    nonisolated static func portalBase(of endpoint: URL) -> URL {
        let folder = endpoint.deletingLastPathComponent()
        return folder.lastPathComponent == "server" ? folder.deletingLastPathComponent() : folder
    }
}

nonisolated extension StalkerVODItem {
    func resolvingArtwork(endpoint: URL) -> StalkerVODItem {
        var item = self
        item.screenshot = StalkerClient.screenshotURL(screenshot, endpoint: endpoint)
        return item
    }
}

nonisolated extension StalkerChannel {
    func resolvingArtwork(endpoint: URL) -> StalkerChannel {
        var channel = self
        channel.logo = StalkerClient.logoURL(logo, endpoint: endpoint)
        return channel
    }
}
