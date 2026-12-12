import Testing
@testable import HavenCore

struct DeviceNetworksTests {
    private typealias Entry = DeviceNetworks.Entry

    private static func entry(_ name: String, _ address: String, bits: UInt32 = 24) -> Entry {
        Entry(name: name, address: NetworkAddress(address), mask: UInt32.max << (32 - bits))
    }

    // The connections of an iPhone on 2026-12-11, with a WireGuard VPN and a Dutch provider.
    private static let homeWiFi = entry("en0", "10.0.0.163")
    private static let otherWiFi = entry("en0", "192.168.1.5")
    private static let mobile = entry("pdp_ip0", "10.103.133.92", bits: 32)
    private static let mobileIPv6 = Entry(name: "pdp_ip1")
    private static let provider = entry("ipsec0", "192.0.0.6", bits: 32)
    private static let vpn = entry("utun3", "10.0.0.201", bits: 32)

    private let haven = [NetworkAddress("10.0.0.134")!]

    private func problem(_ entries: Entry...) -> ReachProblem {
        DeviceNetworks(entries: entries).problem(reaching: haven)
    }

    @Test func aDeviceOnTheNetworkOfTheHavenHasTheSameRange() {
        #expect(problem(Self.homeWiFi, Self.mobile, Self.provider) == .sameRange)
    }

    @Test func aDeviceAtHomeWithItsVPNOnHasTheSameRange() {
        #expect(problem(Self.homeWiFi, Self.vpn, Self.mobile) == .sameRange)
    }

    @Test func aMacOnTheHotspotOfTheIPhoneHasTheSameRange() {
        let hotspot = Self.entry("bridge100", "172.20.10.1", bits: 28)
        let network = DeviceNetworks(entries: [hotspot, Self.mobile])

        #expect(network.problem(reaching: [NetworkAddress("172.20.10.2")!]) == .sameRange)
    }

    @Test func aDeviceOnADifferentWiFiHasItsVPNOff() {
        #expect(problem(Self.otherWiFi, Self.mobile, Self.provider) == .vpnOff)
    }

    @Test func theMobileNetworkIsNoVPN() {
        #expect(problem(Self.mobile, Self.mobileIPv6, Self.provider) == .vpnOff)
    }

    @Test func theMobileNetworkIsNotTheNetworkOfTheHaven() {
        let mobileInTheRangeOfTheHaven = Self.entry("pdp_ip0", "10.0.0.77")

        #expect(problem(mobileInTheRangeOfTheHaven) == .vpnOff)
    }

    @Test func aMobileNetworkWithOnlyIPv6IsANetwork() {
        #expect(problem(Self.mobileIPv6) == .vpnOff)
    }

    @Test(arguments: ["utun3", "ipsec1", "ppp0"])
    func aVPNWithAPrivateAddressIsOn(_ name: String) {
        #expect(problem(Self.mobile, Self.entry(name, "10.0.0.201", bits: 32)) == .vpnOn)
    }

    @Test func aVPNConnectionWithoutAnIPv4AddressIsNotOn() {
        #expect(problem(Self.otherWiFi, Entry(name: "utun0")) == .vpnOff)
    }

    @Test func aDeviceWithoutAConnectionHasNoNetwork() {
        #expect(problem() == .noNetwork)
        #expect(problem(Self.provider) == .noNetwork)
    }

    @Test func aVPNThatStaysWithoutANetworkIsNoNetwork() {
        #expect(problem(Self.vpn) == .noNetwork)
    }

    @Test func aHavenWithoutAHomeAddressNeverHasTheSameRange() {
        #expect(DeviceNetworks(entries: [Self.homeWiFi]).problem(reaching: []) == .vpnOff)
    }

    @Test func theListOfThisMacHasNoAddressOfTheMacItself() {
        let entries = DeviceNetworks.current().entries

        #expect(!entries.contains { $0.name.hasPrefix("lo") })
        #expect(!entries.contains { $0.address?.isLoopback == true })
    }
}
