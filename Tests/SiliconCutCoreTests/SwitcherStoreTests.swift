import XCTest
@testable import SiliconCutCore

@MainActor
final class SwitcherStoreTests: XCTestCase {
    func testCutSwapsPreviewAndProgram() {
        let store = SwitcherStore(loadDefaultPreset: true)
        let initialPGM = store.programInputID
        let initialPVW = store.previewInputID

        XCTAssertNotNil(initialPGM)
        XCTAssertNotNil(initialPVW)
        XCTAssertNotEqual(initialPGM, initialPVW)

        store.cut()

        XCTAssertEqual(store.programInputID, initialPVW)
        XCTAssertEqual(store.previewInputID, initialPGM)
    }

    func testManualTBarCompletionSwapsBuses() {
        let store = SwitcherStore(loadDefaultPreset: true)
        let initialPVW = store.previewInputID

        store.setTBarProgress(0.5)
        XCTAssertTrue(store.transition.isTransitioning)
        XCTAssertEqual(store.transition.progress, 0.5, accuracy: 0.001)

        store.setTBarProgress(1.0)
        XCTAssertFalse(store.transition.isTransitioning)
        XCTAssertEqual(store.programInputID, initialPVW)
    }

    func testOverlayTogglingAndClearAll() {
        let store = SwitcherStore(loadDefaultPreset: true)
        let titleInput = store.inputs[3]

        store.toggleOverlay(channel: 1, inputID: titleInput.id)
        XCTAssertTrue(store.overlays[0].isVisible)
        XCTAssertEqual(store.tallyState(for: titleInput.id), .overlay)

        store.clearAllOverlays()
        XCTAssertFalse(store.overlays[0].isVisible)
        XCTAssertEqual(store.tallyState(for: titleInput.id), .off)
    }

    func testAudioFollowVideoGain() {
        let store = SwitcherStore(loadDefaultPreset: true)
        guard let camInput = store.inputs.first(where: { $0.kind == .camera }) else {
            return XCTFail("Camera input missing from default preset")
        }

        // Camera starts in Preview (not Program) -> AFV should mute it
        XCTAssertEqual(store.effectiveAudioGain(for: camInput.id), 0.0, accuracy: 0.001)

        // Cut Camera to Program -> AFV opens channel gain
        store.cutDirect(inputID: camInput.id)
        XCTAssertGreaterThan(store.effectiveAudioGain(for: camInput.id), 0.5)
    }

    func testVMixCompatibleAPICommands() {
        let store = SwitcherStore(loadDefaultPreset: true)

        let pvwResp = store.executeAPICommand(function: "PreviewInput", params: ["Input": "3"])
        XCTAssertTrue(pvwResp.hasPrefix("OK"))
        XCTAssertEqual(store.input(for: store.previewInputID)?.number, 3)

        let cutResp = store.executeAPICommand(function: "Cut", params: [:])
        XCTAssertTrue(cutResp.hasPrefix("OK"))
        XCTAssertEqual(store.input(for: store.programInputID)?.number, 3)

        let ftbResp = store.executeAPICommand(function: "FTB", params: [:])
        XCTAssertTrue(ftbResp.hasPrefix("OK"))
        XCTAssertTrue(store.transition.fadeToBlackActive)
    }
}
