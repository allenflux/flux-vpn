import Testing
@testable import flux_vpn

struct flux_vpnTests {

    @Test func profileEncodingRoundTrip() throws {
        var profile = VPNProfile.empty
        profile.serverHost = "203.0.113.10"
        profile.serverPubKey = "test-server-key"
        profile.clientPrivKey = "test-client-key"
        profile.psk = "test-psk"
        profile.tlsSPKIPin = "abcdef"

        #expect(profile.isConfigured == true)

        let json = try ProfileStore.exportJSON(profile)
        let decoded = try ProfileStore.parseJSON(json)
        #expect(decoded == profile)
    }

    @Test func byteFormatting() {
        #expect(ByteFormatter.rate(512) == "512 B/s")
        #expect(ByteFormatter.rate(2048) == "2.0 KB/s")
        #expect(ByteFormatter.total(1024 * 1024) == "1.00 MB")
    }
}
