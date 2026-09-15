import Foundation

public protocol TextInjector: Sendable {
    func inject(_ text: String, into context: InjectionContext) throws
}
