//
//  StalkerClient+PortalFolder.swift
//  Lume
//

import Foundation

extension StalkerClient {
    /// The folder a portal is installed in, from the path of a pasted URL or of
    /// an endpoint: everything before `/stalker_portal`, `/c` or the API script.
    /// Empty for a portal at the host root.
    nonisolated static func portalFolder(ofPath path: String) -> String {
        var segments = path.split(separator: "/")
        if let portal = segments.firstIndex(where: { $0.lowercased() == "stalker_portal" }) {
            segments.removeSubrange(portal...)
        } else {
            if let page = segments.last?.lowercased(), page.hasSuffix(".php") || page.hasSuffix(".html") {
                segments.removeLast()
                if page == "load.php", segments.last?.lowercased() == "server" { segments.removeLast() }
            }
            if segments.last?.lowercased() == "c" { segments.removeLast() }
        }
        return segments.map { "/" + $0 }.joined()
    }
}
