// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import UIKit

/// What an input method needs to compose in: Chinese from pinyin, Japanese from kana, Korean.
///
/// The text itself is on the remote machine, out of reach, so the document the system is shown is a
/// ``TypedDocument``: what was typed here lately and what is being composed. A composition is shown
/// over the keyboard (``KeyboardAccessoryView/composition``) and sent once its words are chosen.
extension InputCaptureView: UITextInput {
    final class Position: UITextPosition {
        let offset: Int
        init(_ offset: Int) { self.offset = offset }
    }

    final class Range: UITextRange {
        let lower: Int, upper: Int
        init(_ lower: Int, _ upper: Int) { (self.lower, self.upper) = (min(lower, upper), max(lower, upper)) }
        override var start: UITextPosition { Position(lower) }
        override var end: UITextPosition { Position(upper) }
        override var isEmpty: Bool { lower == upper }
    }

    private var start: Int { document.compositionStart }
    private var length: Int { document.length }

    private func offset(_ position: UITextPosition) -> Int {
        min(max((position as? Position)?.offset ?? 0, 0), length)
    }

    // MARK: Composing

    var markedTextRange: UITextRange? { document.composition.isEmpty ? nil : Range(start, length) }

    var markedTextStyle: [NSAttributedString.Key: Any]? {
        get { nil }
        set {}
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        let text = markedText ?? ""
        // With ⌘, ⌃ or ⌥ down a letter is half of a shortcut, not the start of a word.
        if !text.isEmpty, document.composition.isEmpty, holdsShortcutModifier {
            type(text)
            return
        }
        document.composition = text
        let count = text.utf16.count
        let location = min(selectedRange.location, count)
        compositionSelection = NSRange(location: location, length: min(selectedRange.length, count - location))
    }

    /// The input method is done with what it was composing, which stands as it is.
    func unmarkText() {
        guard !document.composition.isEmpty else { return }
        type(document.composition)
    }

    /// Types text at the Mac, and keeps it for the keyboard to read back.
    func type(_ text: String) {
        // What was composed, or came more than a letter at a time, was chosen here: letters typed one by
        // one are still the Mac's input method's to compose.
        let isFinal = !document.composition.isEmpty || text.count > 1
        send(document.insert(text), isFinal: isFinal)
    }

    /// Brings the Mac's text up to date with the document.
    func send(_ change: TypedDocument.Change, isFinal: Bool = false) {
        guard !change.isEmpty else { return }
        let isShortcut = holdsShortcutModifier
        for _ in 0..<change.deletions { session?.deleteBackward() }
        if !change.insertion.isEmpty { session?.insertText(change.insertion, isFinal: isFinal) }
        // A shortcut may do anything to the text: ⌥⌫ takes a word and ⌘⌫ a line.
        if isShortcut { forgetDocument() }
    }

    var holdsShortcutModifier: Bool {
        guard let held = session?.uiState.modifiers.activeModifiers else { return false }
        return held.hasCommand || held.hasControl || held.hasOption
    }

    /// Drops what was typed and what is being composed, and tells the input method so.
    func forgetDocument() {
        send(document.settle())
        guard document != TypedDocument() else { return }
        inputDelegate?.textWillChange(self)
        inputDelegate?.selectionWillChange(self)
        document.forget()
        compositionSelection = NSRange(location: 0, length: 0)
        inputDelegate?.selectionDidChange(self)
        inputDelegate?.textDidChange(self)
    }

    // MARK: The document

    func text(in range: UITextRange) -> String? {
        let text = document.text as NSString
        let (lower, upper) = (offset(range.start), offset(range.end))
        return text.substring(with: NSRange(location: lower, length: max(0, upper - lower)))
    }

    func replace(_ range: UITextRange, withText text: String) {
        document.select(offset(range.start)..<max(offset(range.start), offset(range.end)))
        if !text.isEmpty { insertText(text) } else if !range.isEmpty { deleteBackward() }
    }

    var selectedTextRange: UITextRange? {
        get {
            guard !document.composition.isEmpty else { return Range(document.selection.lowerBound, document.selection.upperBound) }
            return Range(min(start + compositionSelection.location, length), min(start + compositionSelection.upperBound, length))
        }
        set {
            guard let newValue else { return }
            guard !document.composition.isEmpty else {
                document.select(offset(newValue.start)..<max(offset(newValue.start), offset(newValue.end)))
                return
            }
            let (lower, upper) = (max(0, offset(newValue.start) - start), max(0, offset(newValue.end) - start))
            compositionSelection = NSRange(location: lower, length: max(0, upper - lower))
        }
    }

    var beginningOfDocument: UITextPosition { Position(0) }
    var endOfDocument: UITextPosition { Position(length) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        Range(offset(fromPosition), offset(toPosition))
    }

    func position(from position: UITextPosition, offset distance: Int) -> UITextPosition? {
        let target = offset(position) + distance
        return (0...length).contains(target) ? Position(target) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset distance: Int) -> UITextPosition? {
        self.position(from: position, offset: direction == .left || direction == .up ? -distance : distance)
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let (a, b) = (offset(position), offset(other))
        return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int { offset(toPosition) - offset(from) }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        direction == .left || direction == .up ? Range(0, offset(position)) : Range(offset(position), length)
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .natural }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: Where it is

    // Nothing of the text is drawn in this view; what asks is pointed at the bottom of it, by the
    // composition over the keyboard.
    private var anchor: CGRect { CGRect(x: bounds.midX, y: bounds.maxY - 1, width: 1, height: 1) }

    func firstRect(for range: UITextRange) -> CGRect { anchor }
    func caretRect(for position: UITextPosition) -> CGRect { anchor }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { Position(length) }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }
}
