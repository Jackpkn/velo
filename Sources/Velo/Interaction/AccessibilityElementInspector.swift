import ApplicationServices
import Foundation
import VeloCore

/// Reads the Accessibility control under a click point (never prompts if denied).
enum AccessibilityElementInspector {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Best-effort lookup of the clicked UI element (`role`, `title`, `identifier`, `value`).
    /// Skips secure text fields so credentials are never captured.
    static func inspectElement(at quartzPoint: CGPoint) -> UIElementInfo? {
        guard isTrusted else { return nil }

        let system = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(system, Float(quartzPoint.x), Float(quartzPoint.y), &elementRef)
        guard err == .success, let element = elementRef else { return nil }

        guard let role = stringAttribute(kAXRoleAttribute, on: element), !role.isEmpty else {
            return nil
        }

        let subrole = stringAttribute(kAXSubroleAttribute, on: element)
        let isPassword = role == "AXSecureTextField" || subrole == "AXSecureTextField"

        let title = stringAttribute(kAXTitleAttribute, on: element)
            ?? stringAttribute(kAXDescriptionAttribute, on: element)
            ?? stringAttribute(kAXHelpAttribute, on: element)
        let identifier = stringAttribute(kAXIdentifierAttribute, on: element)
        let valuePreview: String?
        if isPassword {
            valuePreview = nil
        } else if let raw = stringAttribute(kAXValueAttribute, on: element), !raw.isEmpty {
            valuePreview = raw.count > 48 ? String(raw.prefix(48)) + "…" : raw
        } else {
            valuePreview = nil
        }

        return UIElementInfo(
            role: role,
            title: clean(title),
            identifier: clean(identifier),
            valuePreview: clean(valuePreview)
        )
    }

    private static func stringAttribute(_ name: String, on element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let string = value as? String else {
            return nil
        }
        return string
    }

    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed.count > 64 ? String(trimmed.prefix(64)) + "…" : trimmed
    }
}
