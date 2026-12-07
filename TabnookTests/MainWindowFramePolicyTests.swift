import CoreGraphics
import Testing
@testable import Tabnook

struct MainWindowFramePolicyTests {
    @Test
    func defaultFrameAdaptsToLaptopAndLargeDisplays() {
        let macBookAir = CGRect(x: 0, y: 0, width: 1280, height: 775)
        let airFrame = MainWindowFramePolicy.defaultFrame(for: macBookAir)
        #expect(airFrame.width == 840)
        #expect(airFrame.height == 580)
        #expect(abs(airFrame.midX - macBookAir.midX) <= 0.5)
        #expect(abs(airFrame.midY - macBookAir.midY) <= 0.5)

        let macBookPro16 = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let proFrame = MainWindowFramePolicy.defaultFrame(for: macBookPro16)
        #expect(proFrame.width == 1071)
        #expect(proFrame.height == 734)

        let external4K = CGRect(x: 0, y: 0, width: 2560, height: 1415)
        let largeFrame = MainWindowFramePolicy.defaultFrame(for: external4K)
        #expect(largeFrame.width == 1180)
        #expect(largeFrame.height == 820)
    }

    @Test
    func clampedFramePreservesUserSizeAndPositionWhenOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let userFrame = CGRect(x: 120, y: 180, width: 960, height: 640)

        let restored = MainWindowFramePolicy.clampedFrame(userFrame, within: [screen])
        #expect(restored == userFrame)
    }

    @Test
    func clampedFrameMovesDisconnectedMonitorFrameBackOnScreen() {
        let primaryScreen = CGRect(x: 0, y: 0, width: 1512, height: 940)
        let disconnectedMonitorFrame = CGRect(x: 2400, y: 200, width: 1000, height: 700)

        let restored = MainWindowFramePolicy.clampedFrame(disconnectedMonitorFrame, within: [primaryScreen])
        #expect(restored != nil)
        #expect(restored?.width == 1000)
        #expect(restored?.height == 700)
        #expect(restored?.maxX == primaryScreen.maxX)
        #expect(restored?.minY == 200)
    }

    @Test
    func clampedFrameRejectsInvalidSavedRect() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 940)
        #expect(MainWindowFramePolicy.clampedFrame(.zero, within: [screen]) == nil)
        #expect(MainWindowFramePolicy.clampedFrame(CGRect(x: 0, y: 0, width: 100, height: 100), within: [screen]) == nil)
    }
}
