// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What a software keyboard is shown of the text it types into, which is on the remote machine and
/// out of reach: what it has typed lately, and what it is composing.
///
/// Keyboards edit the text as they would any other. For one character that another app's keyboard
/// deletes, the system selects two, deletes them and puts the first back; dictation deletes and types
/// a sentence again as it understands more of it. Each edit is made here first, and comes back as the
/// ``Change`` that brings the remote machine's text up to date.
public struct TypedDocument: Equatable, Sendable {
    /// What to do at the remote machine's insertion point: delete characters before it, then type.
    public struct Change: Equatable, Sendable {
        public var deletions = 0
        public var insertion = ""

        public var isEmpty: Bool { deletions == 0 && insertion.isEmpty }
    }

    /// Before everything typed: the system deletes only while there is something before the insertion
    /// point, and the remote machine may have text there that was not typed here.
    private static let blanks = String(repeating: " ", count: 64)
    /// How much of what was typed is kept, in characters; it is cut to half of this when it is longer.
    static let limit = 1000

    /// The blanks and what was typed after them, with every edit made.
    private var content = Self.blanks
    /// `content` as the remote machine has it.
    private var sent = Self.blanks
    /// The selected end of `content`, as the UTF-16 offset it starts at.
    private var selectionStart: Int?
    /// What an input method is composing, none of which is typed yet.
    public var composition = "" {
        didSet { if !composition.isEmpty { selectionStart = nil } }
    }

    public init() {}

    public var text: String { content + composition }
    /// Where the composition starts in ``text``, in UTF-16 units.
    public var compositionStart: Int { content.utf16.count }
    public var length: Int { compositionStart + composition.utf16.count }
    /// What is selected of the text before the composition; empty, at its end, when nothing is.
    public var selection: Range<Int> { (selectionStart ?? compositionStart)..<compositionStart }
    /// Whether the remote machine is behind, until ``settle()``.
    public var isUnsettled: Bool { content != sent }

    /// Selects the text from `range` on. The remote insertion point stays where it is, so only a
    /// selection that ends there can be edited; any other leaves nothing selected.
    public mutating func select(_ range: Range<Int>) {
        guard composition.isEmpty, !range.isEmpty, range.lowerBound >= 0, range.upperBound == compositionStart else {
            selectionStart = nil
            return
        }
        selectionStart = (content as NSString).rangeOfComposedCharacterSequence(at: range.lowerBound).location
    }

    /// Text goes in, in place of what is selected or being composed.
    public mutating func insert(_ text: String) -> Change {
        composition = ""
        if selectionStart == nil, !isUnsettled {
            // As it is: an accent typed on its own joins the letter before it on the remote machine.
            content += text
            sent = content
            trim()
            return Change(insertion: text)
        }
        removeSelection()
        content += text
        return settle()
    }

    /// Deletes what is selected, or one character: of the composition while there is one, else of
    /// what was typed. After a selection the change waits for ``settle()``, because the system may put
    /// part of it back at once.
    public mutating func deleteBackward() -> Change {
        if !composition.isEmpty {
            composition.removeLast()
            return Change()
        }
        if selectionStart != nil {
            removeSelection()
            return Change()
        }
        if !content.isEmpty { content.removeLast() }
        return settle()
    }

    /// What the remote machine still has to do.
    public mutating func settle() -> Change {
        let kept = zip(sent, content).prefix { $0 == $1 }.count
        let change = Change(deletions: sent.count - kept, insertion: String(content.dropFirst(kept)))
        trim()
        return change
    }

    /// Something else acted on the remote machine's text, so what is before the insertion point is
    /// not known any more.
    public mutating func forget() {
        self = TypedDocument()
    }

    private mutating func removeSelection() {
        guard let selectionStart else { return }
        content = (content as NSString).substring(to: selectionStart)
        self.selectionStart = nil
    }

    /// Brings the blanks back to their number and drops the oldest text. The two are alike from here.
    private mutating func trim() {
        let missing = Self.blanks.count - content.prefix { $0 == " " }.count
        if missing > 0 { content = String(repeating: " ", count: missing) + content }
        if content.count > Self.blanks.count + Self.limit { content = Self.blanks + content.suffix(Self.limit / 2) }
        sent = content
    }
}
