// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// ASCII that the Mac's input method is not to see.
///
/// The Mac's agent looks every character up in the keyboard layout and presses the key it finds there,
/// so letters sent as text start a word in an input method. Only what no key types is inserted as it
/// is. ASCII therefore goes out in private-use characters, which the Marionette Keys helper on the Mac
/// turns back as the agent inserts them (`RemoteKeyEventTap`, which has the same numbers).
public enum LiteralText {
    /// What is added to an ASCII character's code: a space is U+E020, a tilde U+E07E.
    public static let offset: UInt32 = 0xE000
    static let ascii: ClosedRange<UInt32> = 0x20...0x7E

    public static func marked(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            result.append(ascii.contains(scalar.value) ? Unicode.Scalar(scalar.value + offset) ?? scalar : scalar)
        }
        return String(result)
    }
}
