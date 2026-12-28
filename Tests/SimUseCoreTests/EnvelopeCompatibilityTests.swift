// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing

@Test func publicEnvelopeFunctionReferences() throws {
    // Default arguments do not shorten the type of a function reference.
    typealias Stats = OperationStats.Report
    let _: (Int, ProcessAdvisory?, CommandAdvisory?, Stats?, FileHandle) throws -> Void = JSONEnvelopeWriter.writeSuccess
    let _: (Error, ProcessAdvisory?, CommandAdvisory?, Stats?, FileHandle) -> Void = JSONEnvelopeWriter.writeError
    let success: (Int, ProcessAdvisory?, CommandAdvisory?, Stats?) throws -> Data = JSONEnvelopeWriter.encodeSuccess
    let failure: (Error, ProcessAdvisory?, CommandAdvisory?, Stats?) throws -> Data = JSONEnvelopeWriter.encodeError
    let response: (String?, String, DaemonErrorKind, String?, Bool?) -> DaemonErrorResponse = DaemonErrorResponse.init

    let error = CocoaError(.fileReadUnknown)
    #expect(try success(1, nil, nil, nil) == JSONEnvelopeWriter.encodeSuccess(1))
    #expect(try failure(error, nil, nil, nil) == JSONEnvelopeWriter.encodeError(error))
    #expect(response(nil, "test", .other, nil, false).sent == false)
}
