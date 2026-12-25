import Foundation
import Testing
@testable import NovelReader

@Suite("后台备份协调器")
struct BackgroundBackupCoordinatorTests {

    @Test("离开备份页面后显示后台浮窗，回到当前备份页面自动隐藏冗余浮窗")
    @MainActor
    func floatingBannerVisibilityFollowsActiveChannelAndPagePresence() {
        let coordinator = BackgroundBackupCoordinator()
        coordinator.setStateForTesting(
            webdavIsBusy: true,
            webdavAction: "backup",
            webdavProgress: WebDAVSyncProgress(
                phase: .syncingLocalBooks,
                currentItem: "正在上传《绍宋》",
                overallFraction: 0.55,
                stageCompleted: 1,
                stageTotal: 3
            )
        )

        // User is currently on WebDAV page -> pill suppressed
        coordinator.setChannelVisible(.webdav, visible: true)
        #expect(coordinator.activeFloatingBanner == nil)

        // User navigates back to Bookshelf / Reader -> pill appears with live progress
        coordinator.setChannelVisible(.webdav, visible: false)
        let banner = coordinator.activeFloatingBanner
        #expect(banner?.channel == .webdav)
        #expect(banner?.title == "WebDAV 后台备份中")
        #expect(banner?.detail == "正在上传《绍宋》 (1/3)")
        #expect(banner?.fraction == 0.55)
        #expect(banner?.canCancel == true)

        // User dismisses pill -> pill hides while task stays running
        coordinator.dismissFloatingPill()
        #expect(coordinator.activeFloatingBanner == nil)
        #expect(coordinator.isAnyBackupRunning == true)
    }

    @Test("本地备份打包中离开页面显示浮窗，完成后挂起待导出文件并在返回时光机时一次性取出")
    @MainActor
    func localBackupPendingExportHandoffSurvivesNavigation() {
        let coordinator = BackgroundBackupCoordinator()
        let fakeArchiveURL = URL(fileURLWithPath: "/tmp/guanye_test_backup.guanyebackup")

        coordinator.setStateForTesting(
            localIsBusy: true,
            localWorkingStatus: "正在打包全量数据与本地书…",
            pendingLocalExportURL: fakeArchiveURL
        )

        coordinator.setChannelVisible(.local, visible: false)
        let banner = coordinator.activeFloatingBanner
        #expect(banner?.channel == .local)
        #expect(banner?.title == "本地备份打包中")
        #expect(banner?.fraction == nil)

        // Returning to Time Machine consumes the ready archive URL exactly once
        #expect(coordinator.consumePendingLocalExportURL() == fakeArchiveURL)
        #expect(coordinator.consumePendingLocalExportURL() == nil)
    }

    @Test("观页云空间与 iCloud 在后台同步时均输出对应通道状态")
    @MainActor
    func cloudSpaceAndICloudReportBackgroundBannersWhenAway() {
        let coordinator = BackgroundBackupCoordinator()
        coordinator.setStateForTesting(cloudSpaceIsBusy: true)
        #expect(coordinator.activeFloatingBanner?.channel == .cloudSpace)

        coordinator.setStateForTesting(iCloudIsBusy: true)
        #expect(coordinator.activeFloatingBanner?.channel == .iCloud)
    }
}
