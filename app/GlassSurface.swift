// SPDX-License-Identifier: AGPL-3.0-only
import AppKit
import SwiftUI

@MainActor func glassSurface<Content: View>(
    _ content: Content, fallback: Material, cornerRadius: CGFloat
) -> (controller: NSViewController, isGlass: Bool) {
    let host = NSHostingController(rootView: content)
    guard let glass = MBCreateGlassView(host.view, cornerRadius) else {
        return (NSHostingController(rootView: content.background(fallback)), false)
    }
    let container = NSViewController()
    container.addChild(host)
    container.view = glass
    return (container, true)
}
