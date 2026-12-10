import Testing
@testable import DelosInput

struct KeyComboTests {
    private func code(_ vk: UInt8) -> Int16 { KeyboardMapping.keyCode(vk) }

    @Test func theKeysGoDownInOrderWithTheModifiersHeldAndUpInReverse() {
        let events = KeyCombo([VirtualKey.leftControl, VirtualKey.leftShift, VirtualKey.escape]).events
        #expect(events.map(\.code) == [VirtualKey.leftControl, VirtualKey.leftShift, VirtualKey.escape, VirtualKey.escape, VirtualKey.leftShift, VirtualKey.leftControl].map(code))
        #expect(events.map(\.pressed) == [true, true, true, false, false, false])
        // Control is held for Shift, both for Escape; Escape goes up with both still held, then Shift with Control
        #expect(events.map(\.modifiers) == [[.control], [.control, .shift], [.control, .shift], [.control, .shift], [.control, .shift], [.control]])
    }

    @Test func aSingleKeyIsPressedAndReleased() {
        let events = KeyCombo([VirtualKey.escape]).events
        #expect(events.count == 2 && events[0].pressed && !events[1].pressed)
        #expect(events.allSatisfy { $0.modifiers.isEmpty })
    }

    /// Android's `SpecialKeys.DEFAULTS` (SpecialKeys.kt:73-88): the same fourteen labels, in the same order, with the same
    /// Windows virtual-key codes.
    @Test func theBuiltInCombinationsAreAndroidsFourteen() {
        let android: [(String, [UInt8])] = [
            ("game_menu_send_keys_esc", [27]),
            ("game_menu_send_keys_f11", [122]),
            ("game_menu_send_keys_alt_f4", [164, 115]),
            ("game_menu_send_keys_alt_enter", [164, 13]),
            ("game_menu_send_keys_ctrl_v", [162, 86]),
            ("game_menu_send_keys_win", [91]),
            ("game_menu_send_keys_win_d", [91, 68]),
            ("game_menu_send_keys_win_g", [91, 71]),
            ("game_menu_send_keys_ctrl_alt_tab", [162, 164, 9]),
            ("game_menu_send_keys_shift_tab", [160, 9]),
            ("game_menu_send_keys_win_shift_left", [91, 160, 37]),
            ("game_menu_send_keys_ctrl_alt_shift_f1", [162, 164, 160, 112]),
            ("game_menu_send_keys_ctrl_alt_shift_f12", [162, 164, 160, 123]),
            ("game_menu_send_keys_alt_b", [91, 164, 66]),
        ]
        #expect(SpecialKeys.all.map(\.label) == android.map(\.0))
        #expect(SpecialKeys.all.map(\.combo.keys) == android.map(\.1))
        #expect(SpecialKeys.taskManager.keys == [0xA2, 0xA0, 0x1B])
    }

    @Test func typedCharactersArePressedAsUSKeys() {
        #expect(TypedKeys.combo(for: "a")?.keys == [0x41])
        #expect(TypedKeys.combo(for: "A")?.keys == [VirtualKey.leftShift, 0x41])
        #expect(TypedKeys.combo(for: "7")?.keys == [0x37])
        #expect(TypedKeys.combo(for: "&")?.keys == [VirtualKey.leftShift, 0x37])
        #expect(TypedKeys.combo(for: " ")?.keys == [0x20])
        #expect(TypedKeys.combo(for: "?")?.keys == [VirtualKey.leftShift, 0xBF])
        #expect(TypedKeys.combo(for: "é") == nil)
        #expect(TypedKeys.combo(for: "😀") == nil)
    }
}
