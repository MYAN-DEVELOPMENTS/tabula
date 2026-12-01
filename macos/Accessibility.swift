import AppKit
import ApplicationServices

extension AXUIElement {
    func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else { return nil }
        return value
    }

    func element(_ name: String) -> AXUIElement? {
        guard let value = attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func isSettable(_ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, name as CFString, &settable) == .success && settable.boolValue
    }

    @discardableResult
    func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self, name as CFString, value) == .success
    }

    var frame: CGRect? {
        guard let position = attribute(kAXPositionAttribute), let size = attribute(kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    var minimized: Bool? { attribute(kAXMinimizedAttribute) as? Bool }

    var isInvalid: Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }
    var fullScreen: Bool { attribute("AXFullScreen") as? Bool == true }

    func setFrame(_ frame: CGRect, current: CGRect) {
        var size = frame.size
        let resizing = abs(current.width - frame.width) > 1 || abs(current.height - frame.height) > 1
        if resizing, let value = AXValueCreate(.cgSize, &size) {
            set(kAXSizeAttribute, value)
        }
        if resizing || abs(current.minX - frame.minX) > 1 || abs(current.minY - frame.minY) > 1 {
            move(to: frame.origin)
        }
    }

    func move(to position: CGPoint) {
        var point = position
        if let value = AXValueCreate(.cgPoint, &point) {
            set(kAXPositionAttribute, value)
        }
    }
}

struct Window {
    let element: AXUIElement
    let application: NSRunningApplication

    var properties: [String: String] {
        let bundle = application.bundleIdentifier ?? ""
        return [
            "class": application.localizedName ?? bundle,
            "instance": bundle,
            "bundle_id": bundle,
            "title": element.attribute(kAXTitleAttribute) as? String ?? "",
            "window_role": element.attribute(kAXSubroleAttribute) as? String ?? ""
        ]
    }

    var manageable: Bool {
        element.attribute(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole &&
        !element.fullScreen && element.minimized == false &&
        element.isSettable(kAXPositionAttribute) && element.isSettable(kAXSizeAttribute) &&
        element.isSettable(kAXMinimizedAttribute)
    }

    func raise() {
        if !application.isActive {
            application.activate(options: [])
        }
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        let appElement = AXUIElementCreateApplication(application.processIdentifier)
        appElement.set(kAXFocusedWindowAttribute, element)
    }

    func close() {
        if let button = element.element(kAXCloseButtonAttribute) {
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
    }
}

func cursorPosition() -> CGPoint? {
    CGEvent(source: nil)?.location
}
