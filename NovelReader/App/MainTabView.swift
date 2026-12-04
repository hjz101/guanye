import SwiftUI

struct MainTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @State private var uiBridge = LegadoUIBridge.shared
    @State private var lockManager = AppLockManager()

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            TabView {
                Tab {
                    BookshelfView()
                } label: {
                    ThemeTabLabel(title: "书架", slot: .tabBookshelf)
                }

                Tab {
                    DiscoverView()
                } label: {
                    ThemeTabLabel(title: "发现", slot: .tabDiscover)
                }

                Tab {
                    SettingsView()
                } label: {
                    ThemeTabLabel(title: "设置", slot: .tabSettings)
                }

                Tab(role: .search) {
                    SourceSearchView()
                } label: {
                    ThemeTabLabel(title: "搜索", slot: .tabSearch)
                }
            }
            .tint(palette.accent)

            if lockManager.isLocked {
                studyLockOverlay
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .onAppear {
            if settings.appLockEnabled {
                lockManager.lockIfNeeded(enabled: true)
                Task { await lockManager.authenticate() }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && settings.appLockEnabled {
                lockManager.lockIfNeeded(enabled: true)
            } else if newPhase == .active && lockManager.isLocked {
                Task { await lockManager.authenticate() }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = uiBridge.toastMessage {
                Text(toast)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(radius: 8)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: uiBridge.toastMessage)
        .sheet(item: $uiBridge.activeBrowserRequest) { req in
            LegadoWebViewSheet(request: req) { result in
                uiBridge.finishBrowser(result: result)
            }
        }
    }

    private var studyLockOverlay: some View {
        ZStack {
            palette.canvasGradient.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(palette.accent)
                Text("私人书房已锁定")
                    .font(.bookSerif(size: 24, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                if let err = lockManager.authError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Button {
                    Task { await lockManager.authenticate() }
                } label: {
                    Label("使用 \(lockManager.biometryDisplayName) 解锁", systemImage: "faceid")
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .padding(.top, 6)
            }
            .padding(32)
        }
    }
}
