import Foundation
import LocalAuthentication
import Testing

@testable import Digues

struct DeviceOwnerTests {
    @Test func onlyAMissingPasscodeSkipsAuthentication() {
        let error = { (code: LAError.Code) in NSError(domain: LAErrorDomain, code: code.rawValue) }
        #expect(DeviceOwner.isPasscodeMissing(error(.passcodeNotSet)))
        #expect(!DeviceOwner.isPasscodeMissing(error(.biometryLockout)))
        #expect(!DeviceOwner.isPasscodeMissing(error(.notInteractive)))
        #expect(!DeviceOwner.isPasscodeMissing(nil))
        #expect(!DeviceOwner.isPasscodeMissing(NSError(domain: NSCocoaErrorDomain, code: LAError.Code.passcodeNotSet.rawValue)))
    }
}
