import Foundation
import MurmurCore
import Refinery

public struct MurmurSettings: Codable, Sendable, Equatable {
    public var pausesMediaDuringDictation: Bool
    public var inputDevice: InputDeviceSetting
    public var refinery: RefinerySettings

    public init(
        pausesMediaDuringDictation: Bool = true,
        inputDevice: InputDeviceSetting = .systemDefault,
        refinery: RefinerySettings = RefinerySettings()
    ) {
        self.pausesMediaDuringDictation = pausesMediaDuringDictation
        self.inputDevice = inputDevice
        self.refinery = refinery
    }
}
