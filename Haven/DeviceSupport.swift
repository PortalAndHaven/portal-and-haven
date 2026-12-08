import AppKit
import CoreImage.CIFilterBuiltins
import CoreWLAN
import HavenLink
import SwiftUI

extension DeviceKind {
    var systemImage: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        }
    }

    // The name of the kind in a sentence, as in "Click Confirm only if this iPhone is yours."
    var title: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        }
    }
}

extension AddressKind {
    // The name of a kind of network without an address.
    var title: String {
        switch self {
        case .homeNetwork: "Home network"
        case .vpn: "VPN"
        }
    }
}

extension HavenNetwork {
    // The name of the connection as System Settings shows it. A home network is Wi-Fi or a cable.
    var title: String {
        switch kind {
        case .vpn: "VPN"
        case .homeNetwork: NetworkNames.isWiFi(interface) ? "Wi-Fi" : "Ethernet"
        }
    }

    // For example "Wi-Fi · 192.168.1.20".
    var label: String {
        "\(title) · \(address)"
    }
}

enum NetworkNames {
    static func isWiFi(_ interface: String) -> Bool {
        CWWiFiClient.shared().interfaceNames()?.contains(interface) ?? false
    }

    // "Wi-Fi · 192.168.1.20 and VPN · 100.64.0.10"
    static func list(_ networks: [HavenNetwork]) -> String {
        ListFormatter.localizedString(byJoining: networks.map(\.label))
    }
}

// The picture of a QR code for a text. Each small square of the code is one pixel. So a view
// must show it without smoothing. The picture is a bitmap for that reason: Core Image smooths
// its own kind of picture when a view makes it larger.
enum QRCode {
    private static let squareColor = CIColor(red: 0x16 / 255, green: 0x14 / 255, blue: 0x1C / 255)

    static func image(of text: String) -> NSImage? {
        let code = CIFilter.qrCodeGenerator()
        code.message = Data(text.utf8)
        code.correctionLevel = "M"

        let colors = CIFilter.falseColor()
        colors.inputImage = code.outputImage
        colors.color0 = squareColor
        colors.color1 = .white

        // Without a color space the picture gets the colors of the display and not the sRGB color
        // of the design.
        guard
            let output = colors.outputImage,
            let pixels = CIContext().createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        else {
            return nil
        }
        return NSImage(cgImage: pixels, size: output.extent.size)
    }
}
