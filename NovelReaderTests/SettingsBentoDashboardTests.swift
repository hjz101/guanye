import Testing
@testable import NovelReader

@Suite("设置页琉璃微光 Bento 布局")
struct SettingsBentoDashboardTests {

    @Test("六种宋瓷釉色在浅深模式与降低透明度下均保持克制透明度区间")
    func porcelainGlazeOpacitiesStayRestrained() {
        #expect(SettingsBentoGlaze.allCases.count == 6)
        for glaze in SettingsBentoGlaze.allCases {
            let light = glaze.washOpacity(isDark: false, reduceTransparency: false)
            let dark = glaze.washOpacity(isDark: true, reduceTransparency: false)
            let reducedLight = glaze.washOpacity(isDark: false, reduceTransparency: true)
            let reducedDark = glaze.washOpacity(isDark: true, reduceTransparency: true)

            #expect(light > 0.05 && light <= 0.20)
            #expect(dark > 0.08 && dark <= 0.25)
            #expect(reducedLight > 0.05 && reducedLight <= 0.20)
            #expect(reducedDark > 0.08 && reducedDark <= 0.25)
        }
    }
}
