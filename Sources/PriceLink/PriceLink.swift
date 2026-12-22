import Foundation

/// The one question the app can ask its network helper. It takes no arguments, so nothing can be sent out with it.
@objc public protocol PriceFetching {
    func fetchPrices(reply: @escaping @Sendable (Data?, String?) -> Void)
}

public let priceServiceName = "local.token-daily.prices"
