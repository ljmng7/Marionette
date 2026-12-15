// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import RemoteDesktopInteraction

struct TypedDocumentTests {
    /// A document and the text on the machine it is typed at.
    private struct Desk {
        var document = TypedDocument()
        var remote = ""

        mutating func apply(_ change: TypedDocument.Change) {
            remote.removeLast(min(change.deletions, remote.count))
            remote += change.insertion
        }
        mutating func insert(_ text: String) { apply(document.insert(text)) }
        mutating func delete() { apply(document.deleteBackward()) }
        mutating func settle() { apply(document.settle()) }

        /// How the system deletes one character for another app's keyboard.
        mutating func deleteForAKeyboard() {
            let characters = Array(document.text.suffix(2))
            let end = document.length
            document.select(end - characters.map { String($0).utf16.count }.reduce(0, +)..<end)
            delete()
            insert(String(characters[0]))
        }
    }

    @Test func whatWasTypedIsFoundBeforeTheInsertionPoint() {
        var desk = Desk()
        desk.document.composition = "语音"
        #expect(desk.document.length == desk.document.compositionStart + 2)
        #expect(desk.remote.isEmpty)
        desk.insert("语音")
        #expect(desk.document.composition.isEmpty)
        #expect(desk.document.text.hasSuffix(" 语音"))
        #expect(desk.remote == "语音")
    }

    @Test func aSentenceTypedAgainReplacesTheOneBefore() {
        var desk = Desk()
        for sentence in ["今天", "今天天气", "今天天气很好👋🏽", "今天天气很好。"] {
            let before = desk.remote.count
            for _ in 0..<before { desk.deleteForAKeyboard() }
            #expect(desk.remote.isEmpty)
            desk.insert(sentence)
            #expect(desk.remote == sentence)
        }
    }

    @Test func aKeyboardDeletesTextThatWasNotTypedHere() {
        var desk = Desk()
        desk.remote = "already there"
        for _ in 0..<6 { desk.deleteForAKeyboard() }
        #expect(desk.remote == "already")
        desk.insert("!")
        #expect(desk.remote == "already!")
    }

    @Test func aSelectionIsReplacedOrDeletedOnceItSettles() {
        var desk = Desk()
        desk.insert("你好")
        let end = desk.document.length
        desk.document.select(end - 1..<end)
        desk.insert("们")
        #expect(desk.remote == "你们")
        desk.document.select(end - 2..<end)
        desk.delete()
        #expect(desk.remote == "你们")
        #expect(desk.document.isUnsettled)
        desk.settle()
        #expect(desk.remote.isEmpty)
        #expect(!desk.document.isUnsettled)
    }

    @Test func aSelectionAwayFromTheInsertionPointIsNone() {
        var desk = Desk()
        desk.insert("你好")
        let end = desk.document.length
        desk.document.select(end - 2..<end - 1)
        #expect(desk.document.selection.isEmpty)
        desk.delete()
        #expect(desk.remote == "你")
    }

    @Test func deletingTakesFromTheCompositionFirst() {
        var desk = Desk()
        desk.insert("你👋🏽")
        desk.document.composition = "n"
        desk.delete()
        #expect(desk.document.composition.isEmpty)
        #expect(desk.remote == "你👋🏽")
        desk.delete()
        #expect(desk.remote == "你")
    }

    @Test func thereIsAlwaysSomethingToDelete() {
        var document = TypedDocument()
        let start = document.compositionStart
        for _ in 0..<200 { #expect(document.deleteBackward() == .init(deletions: 1)) }
        #expect(document.compositionStart == start)
    }

    @Test func anAccentIsTypedAsItIs() {
        var document = TypedDocument()
        _ = document.insert("e")
        #expect(document.insert("\u{301}") == .init(insertion: "\u{301}"))
    }

    @Test func onlyTheLatestTextIsKept() {
        var document = TypedDocument()
        _ = document.insert(String(repeating: "a", count: TypedDocument.limit))
        _ = document.insert("你好")
        #expect(document.text.count < TypedDocument.limit)
        #expect(document.text.hasSuffix("a你好"))
        document.forget()
        #expect(document == TypedDocument())
    }
}
