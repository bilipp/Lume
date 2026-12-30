import Foundation
@testable import Lume
import Testing

/// Answers a portal's API on one path and 404s everywhere else, so a client's
/// handshake settles on that endpoint whatever form of the URL was pasted.
private final nonisolated class ArtworkPortalProtocol: URLProtocol {
    // `URLProtocol` requires these as `class func` overrides — `static` can't
    // override.
    // swiftlint:disable:next static_over_final_class
    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let apiPath = components.host == "root.portal.example.com" ? "/portal.php" : "/stalker_portal/server/load.php"
        let action = components.queryItems?.first { $0.name == "action" }?.value
        let body: String? = switch action {
        case _ where components.path != apiPath: nil
        case "handshake": #"{"js":{"token":"TESTTOKEN"}}"#
        case "get_all_channels": #"{"js":{"data":[{"id":"5","name":"News","cmd":"ffmpeg http://localhost/5","logo":"5.png"}]}}"#
        case "get_ordered_list":
            #"{"js":{"total_items":"1","max_page_items":"14","data":[{"id":"9","name":"A Film","cmd":"/media/9.mpg","screenshot_uri":"/stalker_portal/screenshots/1/9.jpg"}]}}"#
        default: #"{"js":{"status":"1"}}"#
        }
        guard let response = HTTPURLResponse(
            url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body ?? "not found").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct StalkerArtworkTests {
    private let subfolder = URL(string: "https://portal.example.com/stalker_portal/server/load.php")!

    private func makeClient(portalURL: String) -> StalkerClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtworkPortalProtocol.self]
        return StalkerClient(
            configuration: StalkerClient.Configuration(portalURL: portalURL, macAddress: "00:1A:79:00:00:03"),
            urlSession: URLSession(configuration: config)
        )
    }

    @Test(arguments: [
        ("http://portal.example.com:8080/portal.php", "http://portal.example.com:8080/"),
        ("http://portal.example.com/server/load.php", "http://portal.example.com/"),
        ("https://portal.example.com/stalker_portal/server/load.php", "https://portal.example.com/stalker_portal/")
    ])
    func `portal base is the folder above the endpoint`(endpoint: String, base: String) throws {
        let url = try #require(URL(string: endpoint))
        #expect(StalkerClient.portalBase(of: url).absoluteString == base)
    }

    @Test func `a screenshot path resolves against the portal host`() {
        #expect(StalkerClient.screenshotURL("/stalker_portal/screenshots/1/9.jpg", endpoint: subfolder)
            == "https://portal.example.com/stalker_portal/screenshots/1/9.jpg")
        #expect(StalkerClient.screenshotURL("screenshots/1/9.jpg", endpoint: subfolder)
            == "https://portal.example.com/stalker_portal/screenshots/1/9.jpg")
    }

    @Test func `a logo file name resolves to the portal's logo folder`() {
        #expect(StalkerClient.logoURL("5.png", endpoint: subfolder)
            == "https://portal.example.com/stalker_portal/misc/logos/320/5.png")
        #expect(StalkerClient.logoURL("News HD.png", endpoint: subfolder)
            == "https://portal.example.com/stalker_portal/misc/logos/320/News%20HD.png")
        #expect(StalkerClient.logoURL("/logos/5.png", endpoint: subfolder) == "https://portal.example.com/logos/5.png")
    }

    @Test func `full URLs stay as they are and empty values become nil`() {
        let full = "http://images.example.com/a/5.png?size=2"
        #expect(StalkerClient.screenshotURL(full, endpoint: subfolder) == full)
        #expect(StalkerClient.logoURL(full, endpoint: subfolder) == full)
        #expect(StalkerClient.logoURL("", endpoint: subfolder) == nil)
        #expect(StalkerClient.screenshotURL(nil, endpoint: subfolder) == nil)
    }

    @Test(arguments: [
        "https://portal.example.com/stalker_portal/", "https://portal.example.com/stalker_portal/c/", "https://portal.example.com"
    ])
    func `client returns absolute picture URLs for every pasted form`(portalURL: String) async throws {
        let client = makeClient(portalURL: portalURL)
        let channels = try await client.getAllChannels()
        let movies = try await client.getOrderedList(type: "vod", categoryId: "7", page: 1).items
        #expect(channels.first?.logo == "https://portal.example.com/stalker_portal/misc/logos/320/5.png")
        #expect(movies.first?.screenshot == "https://portal.example.com/stalker_portal/screenshots/1/9.jpg")
    }

    @Test func `a portal at the host root keeps its logos there`() async throws {
        let channels = try await makeClient(portalURL: "http://root.portal.example.com:8080/c/").getAllChannels()
        #expect(channels.first?.logo == "http://root.portal.example.com:8080/misc/logos/320/5.png")
    }
}
