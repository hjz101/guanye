import Foundation
import SwiftUI

/// Pure, stateless routing engine that resolves the active global/reader `ThemePack`
/// and preferred `ColorScheme` from bindings, day/night schedules, and solar time.
enum ThemeResolver {
    struct RoutingContext {
        let allPacks: [ThemePack]
        let activePack: ThemePack
        let readerPack: ThemePack?
        let activeBookOverrideID: UUID?
        let activeBookGroupOverride: String?
        let bookThemeBindings: [String: String]
        let groupThemeBindings: [String: String]
        let appearanceMode: AppAppearanceMode
        let autoSwitchDayNightPacks: Bool
        let useSolarDayNight: Bool
        let useScheduledDayNight: Bool
        let nightStartMinutes: Int
        let nightEndMinutes: Int
        let dayPackID: String
        let nightPackID: String
    }

    /// Evaluates whether `date` falls inside `[nightStartMinutes, nightEndMinutes)` (supports overnight wrap).
    static func isScheduledNight(
        at date: Date = .now,
        nightStartMinutes: Int,
        nightEndMinutes: Int,
        calendar: Calendar = .current
    ) -> Bool {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if nightStartMinutes == nightEndMinutes { return false }
        if nightStartMinutes < nightEndMinutes {
            return nowMin >= nightStartMinutes && nowMin < nightEndMinutes
        } else {
            return nowMin >= nightStartMinutes || nowMin < nightEndMinutes
        }
    }

    /// Resolves root `WindowGroup` preferred `ColorScheme`, honoring solar or scheduled night windows.
    static func effectivePreferredColorScheme(context: RoutingContext, now: Date) -> ColorScheme? {
        if context.autoSwitchDayNightPacks && context.useSolarDayNight {
            return SolarTimeCalculator.isNight(at: now) ? .dark : .light
        }
        if context.autoSwitchDayNightPacks && context.useScheduledDayNight {
            return isScheduledNight(
                at: now,
                nightStartMinutes: context.nightStartMinutes,
                nightEndMinutes: context.nightEndMinutes
            ) ? .dark : .light
        }
        return context.appearanceMode.preferredColorScheme
    }

    static func boundThemePackID(
        forShelfGroup groupName: String,
        groupThemeBindings: [String: String],
        allPacks: [ThemePack]
    ) -> String? {
        let key = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let id = groupThemeBindings[key],
              allPacks.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    /// Resolves the active global pack honoring:
    /// 1) per-book binding, 2) shelf-group binding, 3) Day/Night auto-switch, 4) global active pack.
    static func effectivePack(
        context: RoutingContext,
        colorScheme: ColorScheme,
        now: Date
    ) -> ThemePack {
        if let bound = overrideBoundPack(context: context) {
            return bound
        }
        guard context.autoSwitchDayNightPacks else { return context.activePack }
        let useNight: Bool
        if context.useSolarDayNight {
            useNight = SolarTimeCalculator.isNight(at: now)
        } else if context.useScheduledDayNight {
            useNight = isScheduledNight(
                at: now,
                nightStartMinutes: context.nightStartMinutes,
                nightEndMinutes: context.nightEndMinutes
            )
        } else {
            useNight = (colorScheme == .dark)
        }
        let targetID = useNight ? context.nightPackID : context.dayPackID
        return context.allPacks.first(where: { $0.id == targetID }) ?? context.activePack
    }

    /// Resolves the active reader pack honoring:
    /// 1) per-book binding, 2) shelf-group binding, 3) independent `readerPack`, 4) global `effectivePack`.
    static func effectiveReaderPack(
        context: RoutingContext,
        colorScheme: ColorScheme,
        now: Date
    ) -> ThemePack {
        if let bound = overrideBoundPack(context: context) {
            return bound
        }
        if let dedicated = context.readerPack {
            return dedicated
        }
        return effectivePack(context: context, colorScheme: colorScheme, now: now)
    }

    private static func overrideBoundPack(context: RoutingContext) -> ThemePack? {
        if let overrideBookID = context.activeBookOverrideID,
           let boundID = context.bookThemeBindings[overrideBookID.uuidString],
           let boundPack = context.allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        if let group = context.activeBookGroupOverride,
           let boundID = boundThemePackID(
               forShelfGroup: group,
               groupThemeBindings: context.groupThemeBindings,
               allPacks: context.allPacks
           ),
           let boundPack = context.allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        return nil
    }
}
