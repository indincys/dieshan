import Foundation
import PriceLink

/// Downloads the public models.dev price list and nothing else. It runs in its own sandbox, which allows the
/// network but no session files; the app that reads the sessions has the files but no network.
final class Fetcher: NSObject, PriceFetching {
    func fetchPrices(reply: @escaping @Sendable (Data?, String?) -> Void) {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "price-list-reader"]
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 120
        let session = URLSession(configuration: c)
        session.dataTask(with: URL(string: "https://models.dev/api.json")!) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, status == 200 { reply(data, nil) } else { reply(nil, error?.localizedDescription ?? "HTTP \(status)") }
            session.finishTasksAndInvalidate()
        }.resume()
    }
}

/// Once a day's work is a second of downloading, so it does not stay: launchd starts it again when it is next needed.
final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: PriceFetching.self)
        c.exportedObject = Fetcher()
        c.invalidationHandler = { exit(0) }
        c.resume()
        return true
    }
}

let delegate = Listener()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
