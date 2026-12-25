import CoreGraphics
import Testing
@testable import NovelReader

@Suite("设置页极简现代折扇布局")
struct SettingsFoldingFanTests {

    @Test("五片扇骨角度严密闭合覆盖目标弧度且选中扇面显著展宽")
    func fanSectorsCoverTotalArcAndExpandActiveBlade() {
        for active in 0..<5 {
            let sectors = FanLayoutGeometry.sectors(
                count: 5,
                activeIndex: active,
                startDegrees: -172,
                endDegrees: -78,
                activeWeight: 2.75
            )
            #expect(sectors.count == 5)
            #expect(abs(sectors.first!.startDegrees - (-172)) < 0.001)
            #expect(abs(sectors.last!.endDegrees - (-78)) < 0.001)

            // Contiguous with zero gaps or overlaps
            for i in 1..<sectors.count {
                #expect(abs(sectors[i].startDegrees - sectors[i - 1].endDegrees) < 0.001)
            }

            // Active blade must be wider than every collapsed blade
            let activeSpan = sectors[active].spanDegrees
            for sector in sectors where sector.index != active {
                #expect(activeSpan > sector.spanDegrees * 2.0)
            }
        }
    }

    @Test("极坐标换算在右下方枢轴向左上与正上方准确映射")
    func polarPointMappingIsAccurate() {
        let pivot = CGPoint(x: 300, y: 400)
        let up = FanLayoutGeometry.point(pivot: pivot, radius: 100, angleDegrees: -90)
        #expect(abs(up.x - 300) < 0.01)
        #expect(abs(up.y - 300) < 0.01)

        let left = FanLayoutGeometry.point(pivot: pivot, radius: 100, angleDegrees: -180)
        #expect(abs(left.x - 200) < 0.01)
        #expect(abs(left.y - 400) < 0.01)
    }
}
