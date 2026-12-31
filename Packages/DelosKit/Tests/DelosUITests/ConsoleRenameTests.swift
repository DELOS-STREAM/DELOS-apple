import DelosCore
import DelosData
import Testing
@testable import DelosUI
#if DELOS_XBOX
@testable import DelosXbox
#endif

/// The one dialog that names a console, whoever made it (ConsoleRenameTest of DELOS for Android).
@MainActor @Suite struct ConsoleRenameTests {
    private let shell = ShellFixture()

    private func dialog(_ name: String, given: String, save: @escaping @MainActor (String) throws -> Void) throws -> DialogSpec {
        shell.actions.renameConsole(name, given: given, save: save)
        guard case let .dialog(spec)? = shell.layers.layer else { throw CancellationError() }
        return spec
    }

    @Test func itStartsWithTheNameAndSaysTheConsolesOwn() throws {
        var saved: [String] = []
        let spec = try dialog("Attic", given: "Theirs") { saved.append($0) }
        #expect(spec.note == L("ps_rename_note", "Theirs"))
        #expect(spec.fields.map(\.initial) == ["Attic"] && spec.fields.map(\.maxLength) == [24])
        #expect(spec.onConfirm([" Den "]) && saved == [" Den "])
        #expect(shell.toasts.current?.text == L("devices_rename_done_toast", "Den"))
    }

    @Test func anEmptyNameIsTheConsolesOwn() throws {
        var saved: [String] = []
        #expect(try dialog("Attic", given: "Theirs") { saved.append($0) }.onConfirm(["  "]) && saved == ["  "])
        #expect(shell.toasts.current?.text == L("devices_rename_done_toast", "Theirs"))
    }

    /// A name that could not be kept leaves the dialog open and is not said to be the console's.
    @Test func aNameThatWasNotKeptIsNotAnnounced() throws {
        struct Full: Error {}
        #expect(try !dialog("Attic", given: "Theirs") { _ in throw Full() }.onConfirm(["Den"]))
        #expect(shell.toasts.current?.text != L("devices_rename_done_toast", "Den"))
    }

    #if DELOS_XBOX
    @Test func theNamesOfAnXboxAreNeverInAReport() {
        let context = ScrubFacts.xbox(consoles: [XboxKept(id: "F4001122334455AA", given: "Their console", type: "XboxOneS", own: "Attic console")])
        let scrubbed = LogScrubber(context: context).scrub("Stream: Attic console (Their console) id F4001122334455AA ended")
        for secret in ["Attic console", "Their console", "F4001122334455AA"] { #expect(!scrubbed.contains(secret), "\(scrubbed)") }
    }
    #endif
}
