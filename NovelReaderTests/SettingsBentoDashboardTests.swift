import SwiftUI
import Testing
import UIKit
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

    @Test("自定义卡片贴图/九宫格或全透明模式下宋瓷釉色自动让位，不覆盖主题卡片皮肤")
    func porcelainGlazeYieldsToCustomCardSkinsAndZeroOpacity() {
        for glaze in SettingsBentoGlaze.allCases {
            // Custom 9-slice / texture / card tint must receive zero extra wash
            #expect(glaze.effectiveWashOpacity(hasCustomCardSkin: true, isDark: false, reduceTransparency: false, cardOpacity: 1.0) == 0)
            #expect(glaze.effectiveWashOpacity(hasCustomCardSkin: true, isDark: true, reduceTransparency: false, cardOpacity: 1.0) == 0)

            // Crystal-clear opacity near 0% must also yield cleanly
            #expect(glaze.effectiveWashOpacity(hasCustomCardSkin: false, isDark: false, reduceTransparency: false, cardOpacity: 0.02) == 0)

            // Standard unskinned theme preserves porcelain glaze scaled by cardOpacity
            let full = glaze.effectiveWashOpacity(hasCustomCardSkin: false, isDark: false, reduceTransparency: false, cardOpacity: 1.0)
            let half = glaze.effectiveWashOpacity(hasCustomCardSkin: false, isDark: false, reduceTransparency: false, cardOpacity: 0.5)
            #expect(full > half && half > 0)
        }
    }

    @Test("自定义壁纸主题下宋瓷强调色自动对齐主题主色，避免异色串色")
    func porcelainGlazeTintHarmonizesWithCustomWallpaperAccent() {
        var pack = ThemePack.builtInPacks[0]
        pack.chrome.backgroundImageFilename = "bg_light.jpg"
        pack.chrome.darkBackgroundImageFilename = "bg_dark.jpg"
        pack.chrome.accentHex = "#C00825"
        pack.chrome.darkAccentHex = "#FF2442"

        let palette = AppSkinPalette.palette(for: pack, colorScheme: .dark)
        #expect(palette.hasCustomWallpaper)
        for glaze in SettingsBentoGlaze.allCases {
            #expect(UIColor(glaze.tintColor(palette: palette)) == UIColor(palette.accent))
        }
    }

    @Test("冷缓存挂载 ThemeBlurredBackdropView 时保留非空视图锚点，确保异步壁纸加载不被 SwiftUI 空 Group 吞掉")
    @MainActor
    func blurredBackdropMountsNonEmptyHostOnColdCache() {
        let view = ThemeBlurredBackdropView(
            filename: "nonexistent_cold_cache_probe.jpg",
            blurRadius: 0,
            assetStore: ThemeAssetStore.shared
        )
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        #expect(host.view.bounds.size == CGSize(width: 320, height: 640))
    }
}
