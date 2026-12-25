import XCTest

/// A one-finger drag through several points, which XCUICoordinate cannot do. Uses XCTest's private event classes; for tests only.
enum TouchPath {
    static func drag(_ points: [CGPoint], step: TimeInterval = 0.35) throws {
        typealias Start = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias Named = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
        typealias Send = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        func method<T>(_ object: AnyObject, _ name: String, _: T.Type) throws -> (T, Selector) {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector), let implementation = object.method(for: selector) else {
                throw XCTSkip("XCTest no longer has \(name)")
            }
            return (unsafeBitCast(implementation, to: T.self), selector)
        }
        func allocate(_ name: String) throws -> AnyObject {
            guard let type = NSClassFromString(name) as? NSObject.Type,
                  let object = (type as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { throw XCTSkip("XCTest no longer has \(name)") }
            return object
        }
        let rawPath = try allocate("XCPointerEventPath")
        let (start, startName) = try method(rawPath, "initForTouchAtPoint:offset:", Start.self)
        let path = start(rawPath, startName, points[0], 0).takeUnretainedValue()
        let (move, moveName) = try method(path, "moveToPoint:atOffset:", Move.self)
        var time = 0.1
        for (from, to) in zip(points, points.dropFirst()) {
            for part in 1...20 {
                time += step / 20
                let t = CGFloat(part) / 20
                move(path, moveName, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), time)
            }
        }
        let (lift, liftName) = try method(path, "liftUpAtOffset:", Lift.self)
        lift(path, liftName, time + 0.02)
        let rawRecord = try allocate("XCSynthesizedEventRecord")
        let (named, namedName) = try method(rawRecord, "initWithName:interfaceOrientation:", Named.self)
        let record = named(rawRecord, namedName, "drag", 1).takeUnretainedValue()
        _ = record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        let (send, sendName) = try method(record, "synthesizeWithError:", Send.self)
        var error: NSError?
        if !send(record, sendName, &error) { throw error ?? NSError(domain: "TouchPath", code: 1) }
    }
}
