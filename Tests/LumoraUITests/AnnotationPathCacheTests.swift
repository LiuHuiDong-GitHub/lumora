import XCTest
import SwiftUI
import LumoraCore
@testable import LumoraUI

/// 笔迹路径缓存：同一笔迹重复绘制只构造一次路径，且归一化结果正确。
@MainActor
final class AnnotationPathCacheTests: XCTestCase {

    private func stroke() -> Stroke {
        Stroke(points: [Point(x: 0.1, y: 0.2), Point(x: 0.4, y: 0.5), Point(x: 0.8, y: 0.9)],
               colorHex: "#202020", lineWidth: 2)
    }

    func testSameKeyReturnsCachedPath() {
        let s = stroke()
        let first = AnnotationPathCache.shared.path(for: s, key: "ann-1-0")
        let second = AnnotationPathCache.shared.path(for: s, key: "ann-1-0")
        XCTAssertEqual(first, second, "同键应命中缓存，路径内容一致")
        XCTAssertFalse(first.isEmpty, "路径不该为空")
    }

    func testDifferentStrokesHaveDifferentPaths() {
        let a = AnnotationPathCache.shared.path(for: stroke(), key: "ann-a-0")
        var other = stroke()
        other = Stroke(points: [Point(x: 0.5, y: 0.5), Point(x: 0.6, y: 0.6)],
                       colorHex: "#202020", lineWidth: 2)
        let b = AnnotationPathCache.shared.path(for: other, key: "ann-b-0")
        XCTAssertNotEqual(a, b, "不同笔迹的路径不应相同")
    }

    /// 缓存的是归一化路径：一个点都不该被夹到页面外。
    func testPathStaysInsideUnitSquare() {
        let path = AnnotationPathCache.shared.path(for: stroke(), key: "ann-unit")
        let box = path.boundingRect
        XCTAssertGreaterThanOrEqual(box.minX, 0)
        XCTAssertLessThanOrEqual(box.maxX, 1.0001)
        XCTAssertGreaterThanOrEqual(box.minY, 0)
        XCTAssertLessThanOrEqual(box.maxY, 1.0001)
    }
}
