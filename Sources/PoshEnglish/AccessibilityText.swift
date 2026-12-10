import AppKit
import ApplicationServices

/// Thin, typed wrappers over the C Accessibility API. Every call here is a
/// round trip to another app, so callers cache what they can.
///
/// The answers come from other apps, so none is taken on trust: a value has
/// to be of the expected kind, a range has to be a sensible one, and a
/// rectangle has to be made of ordinary numbers. Anything else counts as no
/// answer.
@MainActor
enum AX {
    /// A range with no negative or absurd parts, so that sums cannot overflow.
    static func sane(_ range: CFRange) -> NSRange? {
        guard range.location >= 0, range.length >= 0,
              range.location <= 100_000_000, range.length <= 100_000_000 else {
            return nil
        }
        return NSRange(location: range.location, length: range.length)
    }

    /// A rectangle of finite, moderate numbers. An empty range is often
    /// answered with a rectangle at infinity, which would upset a window.
    static func sane(_ rect: CGRect) -> CGRect? {
        let parts = [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height]
        guard parts.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }),
              rect.size.width >= 0, rect.size.height >= 0 else {
            return nil
        }
        return rect
    }

    static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    static func int(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success
            && settable.boolValue
    }

    @discardableResult
    static func set(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }

    static func range(_ element: AXUIElement, _ attribute: String) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return sane(range)
    }

    static func setRange(_ element: AXUIElement, _ attribute: String, _ range: NSRange) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }

    static func attributeNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    static func parameterizedAttributeNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    /// The element's frame in Cocoa screen coordinates (origin at the bottom left).
    static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue,
              let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              let stated = sane(CGRect(origin: point, size: size)) else {
            return nil
        }
        return CGRect(
            x: stated.minX,
            y: primaryScreenHeight - stated.minY - stated.height,
            width: stated.width,
            height: stated.height
        )
    }

    /// Where a range of the element's text sits on screen, in Cocoa coordinates.
    static func bounds(for range: NSRange, in element: AXUIElement) -> CGRect? {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let rangeValue = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &result
        ) == .success,
              let result,
              CFGetTypeID(result) == AXValueGetTypeID() else {
            return nil
        }
        var stated = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &stated),
              let axRect = sane(stated) else { return nil }
        return CGRect(
            x: axRect.minX,
            y: primaryScreenHeight - axRect.maxY,
            width: axRect.width,
            height: axRect.height
        )
    }

    static func string(for range: NSRange, in element: AXUIElement) -> String? {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let rangeValue = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            rangeValue,
            &result
        ) == .success else {
            return nil
        }
        return result as? String
    }

    /// The character range under a screen point, for apps that cannot report bounds.
    static func range(at point: NSPoint, in element: AXUIElement) -> NSRange? {
        var axPoint = CGPoint(x: point.x, y: primaryScreenHeight - point.y)
        guard let pointValue = AXValueCreate(.cgPoint, &axPoint) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXRangeForPositionParameterizedAttribute as CFString,
            pointValue,
            &result
        ) == .success,
              let result,
              CFGetTypeID(result) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(result as! AXValue, .cfRange, &range) else { return nil }
        return sane(range)
    }
}
