//
//  IMEHelper.swift
//  VoidLink
//
//  Contributed by True砖家 & ginlimeb-ship-it@github on 2026.11.29.
//  All rights reserved.
//


import UIKit
import ObjectiveC

/// Static text-input bridge. UIKit callbacks and per-field state are used on the main thread;
/// only immutable text/event snapshots are passed to the sending queues.
@objc(IMEHelper)
final class IMEHelper: NSObject {
    // Keeps the input field nonempty so we can distinguish Backspace from ordinary input
    // without showing a character in the tvOS system keyboard.
    private static let sentinel = "\u{200B}"

    #if !os(tvOS)
    // Keep state on the input field, rather than sharing it between stream views.
    private static var sentTextKey: UInt8 = 0
    private static var textQueueKey: UInt8 = 0
    #endif

    private override init() {
        super.init()
    }

    @objc static func makeInputField() -> KeyboardInputField {
        let field = KeyboardInputField(frame: .zero)
        field.keyboardType = .default
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        #if !os(tvOS)
        _ = textQueue(for: field)
        setSentText("", for: field)
        #endif
        return field
    }

    @objc(resetTextField:)
    static func resetTextField(_ field: UITextField) {
        // Reset text field back to known state
        field.text = sentinel
        #if !os(tvOS)
        setSentText("", for: field)
        #endif
        // Move the insertion point back to the end of the text box
        field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
    }

    @objc(handleReturn:)
    static func handleReturn(_ field: UITextField) -> Bool {
        #if os(tvOS)
        field.resignFirstResponder()
        field.removeFromSuperview()
        #else
        // Commit any in-progress IME composition and send it before the Return key
        if field.markedTextRange != nil {
            field.unmarkText()
        }
        handleEditingChanged(field)
        textQueue(for: field).async {
            sendUnmodifiedKey(0x0D)
        }
        resetTextField(field)
        #endif
        return false
    }

    @objc(didEndEditing:)
    static func didEndEditing(_ field: UITextField) {
        #if os(tvOS)
        // tvOS sends the completed system/iPhone Remote input session as one UTF-8 string.
        let text = (field.text ?? "").replacingOccurrences(of: sentinel, with: "")
        field.text = ""
        if !text.isEmpty {
            DispatchQueue.global(qos: .userInitiated).async {
                sendUTF8Text(text)
            }
        }
        #endif
    }

    @objc(handleEditingChanged:)
    static func handleEditingChanged(_ field: UITextField) {
        #if !os(tvOS)
        var inputText = field.text ?? ""
        let markedRange = field.markedTextRange

        // While an IME is composing, the marked text isn't final yet. For most IMEs
        // (Japanese, Chinese) it can contain Latin letters that must not reach the host,
        // so only consider the committed text before it and send the rest once it's
        // committed. Hangul being composed is real text that only gets replaced, so
        // send it right away and let the diff below fix it up as it changes.
        if let markedRange, !isHangul(field.text(in: markedRange) ?? "") {
            let committedLength = field.offset(from: field.beginningOfDocument, to: markedRange.start)
            guard committedLength > 0, committedLength <= (inputText as NSString).length else { return }
            inputText = (inputText as NSString).substring(to: committedLength)
        }

        let previousCharacters = composedCharacters(sentText(for: field))
        let queue = textQueue(for: field)
        // If the text became empty, the user pressed backspace past our sentinel.
        // Normally the field held only the sentinel, so that's one backspace on the host.
        // If it still held sent text (holding backspace deletes a whole word at once),
        // delete that text on the host instead.
        if inputText.isEmpty {
            let backspaces = max(previousCharacters.count, 1)
            queue.async { sendReplacement(backspaces: backspaces, text: "") }
            resetTextField(field)
            return
        }

        // Strip our sentinel
        let currentText = inputText.hasPrefix(sentinel)
            ? (inputText as NSString).substring(from: (sentinel as NSString).length)
            : inputText
        // Some IMEs (like Korean) compose by replacing the characters they just typed
        // (ㅎ -> 하 -> 한), so we can't just send what was appended. Instead, find what
        // changed since the last update and send backspaces for the removed characters
        // followed by the new ones.
        let currentCharacters = composedCharacters(currentText)
        var commonLength = 0
        while commonLength < previousCharacters.count,
              commonLength < currentCharacters.count,
              (previousCharacters[commonLength] as NSString).isEqual(to: currentCharacters[commonLength]) {
            commonLength += 1
        }

        let backspaces = previousCharacters.count - commonLength
        let addedText = currentCharacters.dropFirst(commonLength).joined()
        setSentText(currentText, for: field)
        if backspaces > 0 || !addedText.isEmpty {
            queue.async { sendReplacement(backspaces: backspaces, text: addedText) }
        }

        // Reset the text field once the user reaches a point where no IME could still
        // be composing (whitespace or punctuation), or if the text gets long.
        // Resetting after every character breaks IMEs that rewrite previous characters.
        let utf16Text = currentText as NSString
        if markedRange == nil, utf16Text.length > 0 {
            let lastCharacter = utf16Text.character(at: utf16Text.length - 1)
            if utf16Text.length >= 256 ||
                (CharacterSet.whitespacesAndNewlines as NSCharacterSet).characterIsMember(lastCharacter) ||
                (CharacterSet.punctuationCharacters as NSCharacterSet).characterIsMember(lastCharacter) {
                resetTextField(field)
            }
        }
        #endif
    }

    /// Preserve the asynchronous entry point used by the existing UIKeyCommand handlers.
    @objc(sendKeyWithCode:modifierCode:modifiers:)
    static func sendKey(code: UInt16, modifierCode: UInt16, modifiers: UInt8) {
        DispatchQueue.global(qos: .userInitiated).async {
            sendKeyNow(code: code, modifierCode: modifierCode, modifiers: modifiers)
        }
    }

    // Sends the key event synchronously on the calling thread
    private static func sendKeyNow(code: UInt16, modifierCode: UInt16, modifiers: UInt8) {
        let flags = Int8(bitPattern: modifiers)
        // When we want to send a modified key (like uppercase letters) we need to send the
        // modifier ("shift") separately from the key itself.
        if modifiers != 0 {
            LiSendKeyboardEvent(Int16(bitPattern: modifierCode), Int8(KEY_ACTION_DOWN), flags)
        }
        // Let the host know these are not (necessarily) normalized to US English scancodes
        LiSendKeyboardEvent2(Int16(bitPattern: code), Int8(KEY_ACTION_DOWN), flags,
                             Int8(SS_KBE_FLAG_NON_NORMALIZED))
        usleep(50_000)
        LiSendKeyboardEvent2(Int16(bitPattern: code), Int8(KEY_ACTION_UP), flags,
                             Int8(SS_KBE_FLAG_NON_NORMALIZED))
        if modifiers != 0 {
            LiSendKeyboardEvent(Int16(bitPattern: modifierCode), Int8(KEY_ACTION_UP), flags)
        }
    }

    private static func sendUnmodifiedKey(_ code: Int16) {
        LiSendKeyboardEvent(code, Int8(KEY_ACTION_DOWN), 0)
        usleep(50_000)
        LiSendKeyboardEvent(code, Int8(KEY_ACTION_UP), 0)
    }

    private static func sendUTF8Text(_ text: String) {
        text.withCString { bytes in
            _ = LiSendUtf8TextEvent(bytes, UInt32(strlen(bytes)))
        }
    }

    #if !os(tvOS)
    private static func sentText(for field: UITextField) -> String {
        objc_getAssociatedObject(field, &sentTextKey) as? String ?? ""
    }

    private static func setSentText(_ text: String, for field: UITextField) {
        objc_setAssociatedObject(field, &sentTextKey, text, .OBJC_ASSOCIATION_COPY_NONATOMIC)
    }

    private static func textQueue(for field: UITextField) -> DispatchQueue {
        if let queue = objc_getAssociatedObject(field, &textQueueKey) as? DispatchQueue {
            return queue
        }
        let queue = DispatchQueue(label: "VoidLink.KeyboardText")
        objc_setAssociatedObject(field, &textQueueKey, queue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return queue
    }

    // Returns true if the string is non-empty and made up only of Hangul syllables and jamo
    private static func isHangul(_ text: String) -> Bool {
        !text.isEmpty && text.utf16.allSatisfy { c in
            (0x1100...0x11FF).contains(c) ||   // Hangul Jamo
            (0x3130...0x318F).contains(c) ||   // Hangul Compatibility Jamo
            (0xA960...0xA97F).contains(c) ||   // Hangul Jamo Extended-A
            (0xAC00...0xD7A3).contains(c) ||   // Hangul Syllables
            (0xD7B0...0xD7FF).contains(c)      // Hangul Jamo Extended-B
        }
    }

    // Splits a string into user-perceived characters (a Hangul syllable or an emoji is one character)
    private static func composedCharacters(_ text: String) -> [String] {
        let text = text as NSString
        var characters: [String] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length),
                                 options: .byComposedCharacterSequences) { substring, _, _, _ in
            if let substring { characters.append(substring) }
        }
        return characters
    }

    /// Called only on this field's serial text queue.
    private static func sendReplacement(backspaces: Int, text: String) {
        for _ in 0..<backspaces { sendUnmodifiedKey(0x08) }
        guard !text.isEmpty else { return }
        // Check if any characters exist which can't be represented in a basic key event
        let events = text.utf16.map { KeyboardSupport.translateKeyEvent($0, with: []) }
        if events.contains(where: { $0.keycode == 0 }) {
            // We found an unknown key, so send the entire string as UTF-8
            sendUTF8Text(text)
        } else {
            // We didn't find any unknown characters, so send them all as basic key events
            for event in events {
                sendKeyNow(code: event.keycode, modifierCode: event.modifierKeycode, modifiers: event.modifier)
            }
        }
    }
    #endif
}
