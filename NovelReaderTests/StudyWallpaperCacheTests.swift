import Foundation
import Testing
import SwiftUI
import UIKit
@testable import NovelReader

@MainActor
struct StudyWallpaperCacheTests {
    @Test func cachedWallpaperRendersLightAndDarkAtZeroAndDistinctRadii() throws {
        let store = ThemeAssetStore.shared
        let fixturePalette = AppSkinPalette.palette(for: .pureGlass, colorScheme: .light)
        let fixture = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 240)).image { context in
            UIColor(fixturePalette.canvasTop).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 240))
            UIColor(fixturePalette.accent).setFill()
            for row in 0..<8 {
                context.fill(CGRect(x: row.isMultiple(of: 2) ? 0 : 80, y: CGFloat(row * 30), width: 80, height: 30))
            }
        }
        let filename = try store.saveRawAssetData(#require(fixture.pngData()), preferredExtension: "png")
        defer { store.deleteImage(named: filename) }
        #expect(store.blurredImage(named: nil, radius: 12) == nil)
        #expect(store.blurredImage(named: filename, radius: 0) === store.image(named: filename))
        let blurred = try #require(store.blurredImage(named: filename, radius: 12))
        #expect(store.blurredImage(named: filename, radius: 12) === blurred)
        #expect(store.blurredImage(named: filename, radius: 24) !== blurred)
        let output = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Task9B-QA", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (scheme, label) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            for radius in [CGFloat(-1), 0, 12, 24] {
                var palette = AppSkinPalette.palette(for: .pureGlass, colorScheme: scheme)
                palette.backgroundImageFilename = radius < 0 ? nil : filename
                palette.backgroundBlur = max(radius, 0)
                let renderer = ImageRenderer(content:
                    ZStack {
                        StudyCanvasBackgroundView(palette: palette)
                        VStack(alignment: .leading, spacing: 16) {
                            Text("暖灯书房").font(.bookSerif(size: 30, weight: .bold)).foregroundStyle(palette.inkPrimary)
                            Text("夜读长安 · 第七章").foregroundStyle(palette.inkSecondary)
                            Text("读到 70%").font(Font.systemUnoverridden(size: 17, design: .monospaced)).foregroundStyle(palette.inkMuted)
                            Text("灯火映着书页，窗外的风声渐渐远了。").foregroundStyle(palette.inkPrimary).padding(16).studyCard(palette)
                            Spacer()
                        }.padding(24)
                    }.frame(width: 320, height: 480).environment(\.colorScheme, scheme)
                )
                renderer.scale = 1
                let image = try #require(renderer.uiImage)
                #expect(image.size == CGSize(width: 320, height: 480))
                try #require(image.pngData()).write(to: output.appendingPathComponent("study-\(label)-r\(Int(radius)).png"))
            }
        }
    }
}
