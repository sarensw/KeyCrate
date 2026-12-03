import Foundation
import IOKit.hid
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "keyboards")

/// A keyboard connected to this Mac, for Settings' Keyboards page.
struct ConnectedKeyboard: Hashable {
    var name: String            // the product: "Raise", "Apple Internal Keyboard / Trackpad"
    var manufacturer: String?
    var vendorID: Int           // 0 for the built-in keyboard
    var productID: Int
    var transport: String?      // "USB", "Bluetooth"; "FIFO" or "SPU" for the built-in keyboard
    var isBuiltIn: Bool
    var language: String?       // Apple keyboards report their legends: "German"
    var shape: KeyboardShape?   // nil if neither Keyboard Setup Assistant nor the keyboard says
}

enum Keyboards {
    /// One entry per keyboard. Read from the IORegistry, which needs no permission; opening the devices
    /// (IOHIDManagerOpen) would ask for Input Monitoring.
    static func connected() -> [ConnectedKeyboard] {
        // Any keyboard usage, not only the primary one: the Raise's primary usage is consumer control (media keys).
        let matching = [kIOProviderClassKey: kIOHIDDeviceKey, kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard] as CFDictionary
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            log.error("keyboards unreadable")
            return []
        }
        defer { IOObjectRelease(iterator) }
        // What Keyboard Setup Assistant found out about third-party keyboards, by "productID-vendorID-countryCode".
        let types = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.keyboardtype.plist")?["keyboardtype"] as? [String: Int] ?? [:]
        let standardTypes: [UInt32: KeyboardShape] = [kIOHIDStandardTypeANSI: .ansi, kIOHIDStandardTypeISO: .iso, kIOHIDStandardTypeJIS: .jis]
        var keyboards: [ConnectedKeyboard] = []
        var seen: Set<[Int]> = []
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            // Recursive: KeyboardLanguage and StandardType sit on the keyboard driver below the device.
            func value<T>(_ key: String) -> T? {
                IORegistryEntrySearchCFProperty(device, kIOServicePlane, key as CFString, nil, IOOptionBits(kIORegistryIterateRecursively)) as? T
            }
            let vendor: Int = value(kIOHIDVendorIDKey) ?? 0, product: Int = value(kIOHIDProductIDKey) ?? 0
            // A device lists each of its keyboard interfaces; they share its location.
            guard seen.insert([vendor, product, value(kIOHIDLocationIDKey) ?? 0]).inserted else { continue }
            let transport: String? = value(kIOHIDTransportKey)
            let country: Int = value(kIOHIDCountryCodeKey) ?? 0
            // Apple keyboards say their shape themselves. Not LMGetKbdType: that is whichever keyboard typed last.
            let standard: UInt32? = value(kIOHIDStandardTypeKey)
            keyboards.append(ConnectedKeyboard(
                name: value(kIOHIDProductKey) ?? "Keyboard",
                manufacturer: value(kIOHIDManufacturerKey),
                vendorID: vendor,
                productID: product,
                transport: transport,
                isBuiltIn: value(kIOHIDBuiltInKey) ?? ["FIFO", "SPU", "SPI"].contains(transport),
                language: value("KeyboardLanguage"),
                shape: types["\(product)-\(vendor)-\(country)"].flatMap(KeyboardShape.init(keyboardType:)) ?? standard.flatMap { standardTypes[$0] }))
        }
        for k in keyboards {
            // The name stays private: a Bluetooth keyboard's can be its owner's ("Anna's Keyboard").
            log.info("keyboard name=\(k.name) vendor=\(k.vendorID, privacy: .public) product=\(k.productID, privacy: .public) transport=\(k.transport ?? "-", privacy: .public) builtIn=\(k.isBuiltIn, privacy: .public) language=\(k.language ?? "-", privacy: .public) shape=\(k.shape?.rawValue ?? "-", privacy: .public)")
        }
        return keyboards
    }
}
