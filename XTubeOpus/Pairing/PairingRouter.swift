import Foundation

/// Decides how the TV answers each pairing request. Has no networking of its own, so it is fully unit-tested.
struct PairingRouter: Sendable {
    enum Decision: Equatable, Sendable {
        case reply(HTTPReply)
        /// The code is right and a session was supplied; it still has to be checked with X.
        case verify(XCredentials)
        case wrongCode
    }

    let link: PairingLink
    let deviceName: String

    func decide(_ request: HTTPMessage) -> Decision {
        switch (request.method, request.path) {
        case ("GET", "/"):
            return .reply(.html(PairingWebPage.render(link: link, scannedCode: request.query["code"], deviceName: deviceName)))
        case ("GET", "/api/ping"):
            return .reply(.json(PairingPing(deviceName: deviceName)))
        case ("POST", "/api/connect"):
            let submission = PairingRequest(fields: request.fields)
            guard link.code.matches(submission.code) else { return .wrongCode }
            guard let credentials = submission.credentials else {
                return .reply(.json(PairingResponse.failure("No X session found. Paste auth_token, a Cookie header, or a cURL command."), status: 400))
            }
            return .verify(credentials)
        default:
            return .reply(.json(PairingResponse.failure("Not found."), status: 404))
        }
    }

    static let wrongCodeReply = HTTPReply.json(
        PairingResponse.failure("That code doesn’t match the one on your TV."), status: 403
    )
}
