import Carbon
import Cocoa
import InputMethodKit
import TsumugiCore
import TsumugiUI

func tsumugiInputSources() -> [TISInputSource] {
    let filter = [kTISPropertyBundleID as String: Bundle.main.bundleIdentifier ?? ""] as CFDictionary
    return (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]) ?? []
}

func isEnableCapable(_ source: TISInputSource) -> Bool {
    guard let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnableCapable) else { return false }
    return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
}

if CommandLine.arguments.contains("--register") {
    let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
    guard status == noErr else {
        print("register failed: \(status)")
        exit(1)
    }
    let sources = tsumugiInputSources().filter(isEnableCapable)
    for source in sources { TISEnableInputSource(source) }
    print("registered: \(Bundle.main.bundlePath) (\(sources.count) 個の入力ソースを有効化)")
    exit(0)
}

if CommandLine.arguments.contains("--unregister") {
    for source in tsumugiInputSources() { TISDisableInputSource(source) }
    print("unregistered")
    exit(0)
}

let connectionName = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String ?? "Tsumugi_1_Connection"
guard let server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier) else {
    NSLog("Tsumugi: IMKServer を開始できませんでした")
    exit(1)
}
_ = server
let engineLoadedBeforeFirstKey = Engine.shared
let assistPanel = AssistPanel()
NSApplication.shared.run()

@objc(TsumugiInputController)
final class TsumugiInputController: IMKInputController {
    private static let romanMode = "com.apple.inputmethod.Roman"

    private var session: Session?
    private var hadMarkedText = false
    // 外部: 未確定の範囲を返さないアプリ (Electron 系) では、置いた未確定文字列を覚えておかないと手前の文章を読めない
    private var markedString = ""
    private var directInput = false

    private var correction: Correction?
    private let proofGeneration = ProofreadGeneration()
    private static let proofQueue = DispatchQueue(label: "tsumugi.proofread", qos: .utility)

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        session = Engine.shared.makeSession()
        session?.tailProvider = { [weak self] in self?.tailBeforeInsertion() ?? "" }
        session?.onCommit = { [weak self] text in
            self?.textClient?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
            Engine.shared.writingLog.commit(text, app: self?.textClient?.bundleIdentifier())
            self?.hadMarkedText = false
            self?.markedString = ""
            self?.scheduleProofread()
        }
        session?.onAsyncUpdate = { [weak self] in self?.render() }
        session?.contextProvider = { [weak self] in self?.textBeforeCursor() }
    }

    private func textBeforeCursor() -> String? { contextBeforeCursor()?.text }

    // 外部: Chromium 系 (Notion など) はカーソルの手前 100 字ぶんしか即答せず、それより広く尋ねると何も返さない
    private func contextBeforeCursor() -> (text: String, whole: Bool)? {
        guard let client = textClient else { return nil }
        let sel = client.selectedRange()
        var found: (text: String, whole: Bool)?
        // 外部: 文章を読めないアプリは位置 0 を返すことがある
        if sel.location != NSNotFound, sel.location > 0 {
            for limit in [300, 100, 60, 30] {
                let n = min(sel.location, limit)
                if let t = client.attributedSubstring(from: NSRange(location: sel.location - n, length: n))?.string, !t.isEmpty {
                    found = (t, n == sel.location)
                    break
                }
                if n == sel.location, limit <= 100 { break }
            }
        }
        ContextProbe.record(app: client.bundleIdentifier(), location: sel.location, read: found?.text.count)
        return found
    }

    private func tailBeforeInsertion() -> String {
        guard let client = textClient else { return "" }
        let marked = client.markedRange()
        var at = marked.location != NSNotFound && marked.length > 0 ? marked.location : client.selectedRange().location
        // 外部: Electron 系は未確定の範囲を返さず、カーソルは未確定文字列の後ろにある
        let len = (markedString as NSString).length
        if !(marked.location != NSNotFound && marked.length > 0), len > 0, at != NSNotFound, at >= len,
           client.attributedSubstring(from: NSRange(location: at - len, length: len))?.string == markedString {
            at -= len
        }
        guard at != NSNotFound, at > 0 else { return "" }
        let n = min(at, 2)
        return client.attributedSubstring(from: NSRange(location: at - n, length: n))?.string ?? ""
    }

    private var autoSpacingHold = AutoSpacingHold()

    private var textClient: IMKTextInput? { client() }

    private func recordKeyPassedToApp(_ event: NSEvent) {
        let log = Engine.shared.writingLog
        guard log.isEnabled, let client = textClient else { return }
        let app = client.bundleIdentifier()
        guard event.modifierFlags.intersection([.command, .control]).isEmpty else { return }
        switch event.keyCode {
        case 51: log.delete(app: app)
        case 36, 76:
            // 外部: 改行で送信するアプリでは、送信したあとは文章を読めないので、渡す前に残す
            logSnapshot()
            log.direct("\n", app: app)
        default:
            // 外部: 矢印などの機能キーは Unicode の私用領域の文字で届く
            guard let ch = event.characters, !ch.isEmpty,
                  ch.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) else { return }
            log.direct(ch, app: app)
        }
    }

    private func logSnapshot() {
        let log = Engine.shared.writingLog
        guard log.isEnabled, let client = textClient, let text = textBeforeCursor() else { return }
        log.snapshot(text, app: client.bundleIdentifier())
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        // 外部: 英数 (102)・かな (104) はシステムがモードを切り替え済みで、アプリへ流すと空白が入る
        if event.keyCode == 102 || event.keyCode == 104 { return true }
        guard let session else { return false }
        let log = Engine.shared.writingLog
        if log.isEnabled {
            let app = textClient?.bundleIdentifier()
            if session.observation?.app != app || session.observation?.isValid != true {
                session.observation?.end(.left)
                session.observation = log.observation(app: app)
            }
        } else { session.observation = nil }
        let observation = session.observation
        let start = ProcessInfo.processInfo.systemUptime
        defer { if !directInput { observation?.latency(since: start) } }
        proofGeneration.advance()
        if let c = correction {
            correction = nil
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 48, mods.isEmpty, !session.isComposing {
                // 外部: 提案を見て押した Tab をアプリへ渡すとフォーカスが隣の欄へ移るので、反映できなかったときも渡さない
                let report = observation?.application()
                if !applyByReplacingTail(c, report: report) { report?(.failure); assistPanel.hide() }
                return true
            }
            observation?.end(event.keyCode == 53 ? .escape : .continued)
            assistPanel.hide()
        }
        if directInput && !session.isComposing {
            assistPanel.hide()
            if event.keyCode == 51 { autoSpacingHold.deleted(); recordKeyPassedToApp(event); return false }
            let spacingAllowed = autoSpacingHold.takePermission()
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if Engine.shared.autoSpacingEnabled, spacingAllowed, mods.isEmpty,
               let ch = event.characters, ch.count == 1, Spacing.needsSpace(after: tailBeforeInsertion(), before: ch),
               let client = textClient {
                client.insertText(" " + ch, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
                Engine.shared.writingLog.direct(" " + ch, app: client.bundleIdentifier())
                ContextProbe.trace("空白を補った\t英字の前")
                return true
            }
            recordKeyPassedToApp(event)
            return false
        }
        guard let key = KeyMapping.key(for: event) else {
            if session.isComposing {
                // 外部: 入力中に渡すと、入力中の文字を捨てるアプリ (テキストエディット) や次の打鍵で戻すアプリ (Notion) がある
                ContextProbe.trace("入力中にショートカット\t無視")
                return true
            }
            observation?.shortcut(undo: event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
                && event.charactersIgnoringModifiers?.lowercased() == "z")
            observation?.end(.expired)
            assistPanel.hide()
            recordKeyPassedToApp(event)
            return false
        }
        let before = session.view
        let handled = session.handle(key)
        render()
        ContextProbe.trace("キー \(ContextProbe.keyKindWithoutCharacter(key))\t文節 \(before.segments.count)→\(session.view.segments.count)\t字数 \(before.segments.joined().count)→\(session.view.segments.joined().count)\t\(handled ? "処理" : "素通し")")
        if !handled, !session.isComposing {
            if case .backspace = key { autoSpacingHold.deleted(); recordKeyPassedToApp(event); return false }
            let spacingAllowed = autoSpacingHold.takePermission()
            if case .char(let c) = key, Engine.shared.autoSpacingEnabled, spacingAllowed,
               Spacing.needsSpace(after: tailBeforeInsertion(), before: String(c)), let client = textClient {
                client.insertText(" " + String(c), replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
                Engine.shared.writingLog.direct(" " + String(c), app: client.bundleIdentifier())
                ContextProbe.trace("空白を補った\t数字・記号の前")
                return true
            }
            recordKeyPassedToApp(event)
        }
        if !handled, !session.isComposing, session.view.ghost != nil { moveGhostAfterAppMovesCaret() }
        return handled
    }

    private func moveGhostAfterAppMovesCaret() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.session?.isComposing == false else { return }
            self.render()
        }
    }

    override func setValue(_ value: Any!, forTag tag: Int, client sender: Any!) {
        if let mode = value as? String {
            let roman = mode == Self.romanMode
            if roman != directInput {
                session?.observation?.end(.expired)
                directInput = roman
                session?.setDirectInput(roman)
                render()
            }
        }
        super.setValue(value, forTag: tag, client: sender)
    }

    override func commitComposition(_ sender: Any!) {
        ContextProbe.trace("アプリから確定の指示")
        session?.commitAll()
        render()
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        session?.predictionEnabled = Engine.shared.predictionEnabled
        session?.mixed = Engine.shared.mixedSegmenter
        session?.autoSpacing = Engine.shared.autoSpacingEnabled
    }

    override func deactivateServer(_ sender: Any!) {
        ContextProbe.trace("入力先から離れた")
        proofGeneration.advance()
        correction = nil
        session?.observation?.end(.left)
        session?.commitAll()
        proofGeneration.advance()
        session?.observation = nil
        logSnapshot()
        Engine.shared.writingLog.flush()
        session?.resetContext()
        render()
        assistPanel.hide()
        Engine.shared.userModel.saveNow()
        super.deactivateServer(sender)
    }

    private func render() {
        guard let session, let client = textClient else { return }
        let view = session.view
        let none = NSRange(location: NSNotFound, length: NSNotFound)
        var focusOffset = 0
        if view.isComposing {
            let text = NSMutableAttributedString()
            for (i, seg) in view.segments.enumerated() {
                let style = view.focus == i ? kTSMHiliteSelectedConvertedText : kTSMHiliteConvertedText
                let range = NSRange(location: 0, length: (seg as NSString).length)
                let attrs = (mark(forStyle: style, at: range) as? [NSAttributedString.Key: Any]) ?? [:]
                if view.focus == i { focusOffset = text.length }
                text.append(NSAttributedString(string: seg, attributes: attrs))
            }
            client.setMarkedText(text, selectionRange: NSRange(location: text.length, length: 0), replacementRange: none)
            hadMarkedText = true
            markedString = text.string
        } else if hadMarkedText {
            client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: none)
            hadMarkedText = false
            markedString = ""
        }

        let content = AssistContent(view: view)
        guard content != .hidden else {
            let correctionOnScreen = correction != nil
            if !correctionOnScreen { assistPanel.hide() }
            return
        }
        if correction != nil { session.observation?.end(.replaced) }
        correction = nil
        var rect = NSRect.zero
        if view.isComposing {
            client.attributes(forCharacterIndex: focusOffset, lineHeightRectangle: &rect)
        } else {
            // 外部: 未確定の文字列がないと、文字の位置を尋ねても古い位置や空の矩形が返ることがある
            rect = caretRect(client) ?? .zero
        }
        assistPanel.show(content, at: rect == .zero ? nil : rect)
        if case .ghost(let ghost, _) = content { session.displayed(ghost) }
    }

    private func scheduleProofread() {
        let engine = Engine.shared
        guard engine.proofreadEnabled, engine.isNeuralReady, let proofreader = engine.proofreader,
              !Self.unreliableApps.contains(textClient?.bundleIdentifier() ?? "") else { return }
        let ticket = proofGeneration.advance()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.proofGeneration.value == ticket, self.session?.isComposing == false,
                  let (text, whole) = self.contextBeforeCursor() else { return }
            let ignoring = engine.ignoredCorrections
            let keeping = engine.userModel.learnedSurfaces
            Self.proofQueue.async { [weak self] in
                let cancelled = { self?.proofGeneration.value != ticket }
                let found = proofreader.check(text, startsMidway: !whole, ignoring: ignoring, keeping: keeping, isCancelled: cancelled)
                    ?? engine.grammarChecker.check(text, startsMidway: !whole, ignoring: ignoring, keeping: keeping, isCancelled: cancelled)
                DispatchQueue.main.async {
                    guard let self, let found, self.proofGeneration.value == ticket, self.session?.isComposing == false,
                          self.session?.view.ghost == nil,
                          self.textBeforeCursor()?.hasSuffix(found.tail) == true, let client = self.textClient else { return }
                    self.correction = found
                    self.session?.observation?.correction()
                    engine.noteShown(found)
                    let rect = self.caretRect(client)
                    ContextProbe.trace("直しを提案\t\(found.from.count) 字\tカーソルの位置 \(rect.map { "\(Int($0.minX)),\(Int($0.minY))" } ?? "不明")")
                    assistPanel.show(.correction(from: found.from, to: found.to, keysToApply: ["tab"]), at: rect)
                }
            }
        }
    }

    // 外部: 長さ 0 の範囲を尋ねると画面の外の矩形を返すアプリ (Electron) があるので、直前の 1 文字の矩形から求める
    private func caretRect(_ client: IMKTextInput) -> NSRect? {
        func onScreen(_ r: NSRect) -> Bool {
            r.height >= 4 && NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: r.minX, y: r.midY)) }
        }
        let sel = client.selectedRange()
        guard sel.location != NSNotFound else { return nil }
        let reportedCaret = client.firstRect(forCharacterRange: NSRange(location: sel.location, length: 0), actualRange: nil)
        if sel.location > 0 {
            let previous = NSRange(location: sel.location - 1, length: 1)
            let previousRect = client.firstRect(forCharacterRange: previous, actualRange: nil)
            let caretStartsNewLine = client.attributedSubstring(from: previous)?.string.last?.isNewline == true
            if !caretStartsNewLine {
                if onScreen(previousRect) { return NSRect(x: previousRect.maxX, y: previousRect.minY, width: 1, height: previousRect.height) }
            } else {
                if onScreen(reportedCaret) { return reportedCaret }
                if onScreen(previousRect) {
                    // 外部: 改行の直後の位置を答えないアプリがある。改行の矩形は前の行の右端にあるので、その 1 行下で、前の段落の左端とみなす
                    let lineBreakRect = previousRect
                    var left = lineBreakRect.minX
                    let n = min(sel.location - 1, 99)
                    if n > 0, let before = client.attributedSubstring(from: NSRange(location: sel.location - 1 - n, length: n))?.string {
                        let paragraphStartOffset = (before as NSString).length - ((before.components(separatedBy: .newlines).last ?? "") as NSString).length
                        let paragraphHead = client.firstRect(forCharacterRange: NSRange(location: sel.location - 1 - n + paragraphStartOffset, length: 1), actualRange: nil)
                        if onScreen(paragraphHead) { left = min(left, paragraphHead.minX) }
                    }
                    ContextProbe.trace("カーソルの位置を改行の下に推定")
                    return NSRect(x: left, y: lineBreakRect.minY - lineBreakRect.height, width: 1, height: lineBreakRect.height)
                }
            }
        }
        if onScreen(reportedCaret) { return reportedCaret }
        var a = NSRect.zero
        client.attributes(forCharacterIndex: 0, lineHeightRectangle: &a)
        return onScreen(a) ? a : nil
    }

    private func applyByReplacingTail(_ c: Correction, report: ((InputObservation.Application) -> Void)?) -> Bool {
        guard let client = textClient else { return false }
        let sel = client.selectedRange()
        let length = (c.tail as NSString).length
        guard sel.location != NSNotFound, sel.length == 0, sel.location >= length else {
            ContextProbe.trace("直しを反映できず\tカーソルの位置が合わない")
            return false
        }
        var range = NSRange(location: sel.location - length, length: length)
        let current = client.attributedSubstring(from: range)?.string
        guard current == c.tail else {
            ContextProbe.trace("直しを反映できず\t\(current == nil ? "文章を読めない" : "文章が変わっている")")
            return false
        }
        // 外部: Electron は未確定文字列の範囲の指定を無視するので、未確定文字列としては差し替えない
        let lead = min(2, range.location)
        let before = lead > 0 ? client.attributedSubstring(from: NSRange(location: range.location - lead, length: lead))?.string : nil
        let edit = c.edit(before: before ?? "")
        range = NSRange(location: range.location - edit.extend, length: range.length + edit.extend)
        client.insertText(edit.ranged, replacementRange: range)
        if !edit.plain.isEmpty {
            client.insertText(edit.plain, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        }
        Engine.shared.writingLog.fix(from: c.from, to: c.to, app: client.bundleIdentifier())
        ContextProbe.trace("直しを適用")
        assistPanel.hide()
        // 外部: 範囲を指定した置き換えを正しく扱わないアプリがある。読み直して違えば、この版ではそのアプリに提案しない
        let ticket = proofGeneration.advance()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.proofGeneration.value == ticket, let client = self.textClient else { report?(.unknown); return }
            let now = client.selectedRange()
            let n = (c.fixedTail as NSString).length
            let caret = now.location == NSNotFound ? nil : now.location
            let readBack = caret.flatMap { $0 >= n ? client.attributedSubstring(from: NSRange(location: $0 - n, length: n))?.string : nil }
            let check = c.checkApplied(tailStart: sel.location - length, caret: caret, readBack: readBack)
            report?(check.report)
            if check.landed {
                self.scheduleProofread()
            } else {
                Self.markUnreliable(client.bundleIdentifier() ?? "")
                ContextProbe.trace("直しの反映を確認できず\t\(client.bundleIdentifier() ?? "?")")
                // 外部: 入力メソッドからは入れた文字を消せない (範囲の指定を無視するアプリは消す指示も無視する)
                assistPanel.show(.notice("修正結果を確認できませんでした。元に戻すには ⌘Z を押してください"), at: self.caretRect(client))
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    if self?.proofGeneration.value == ticket { assistPanel.hide() }
                }
            }
        }
        return true
    }

    private static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    private static var unreliableApps: Set<String> = {
        let saved = UserDefaults.standard.dictionary(forKey: "unreliableApps") as? [String: String] ?? [:]
        return Set(saved.filter { $0.value == build }.keys)
    }()

    private static func markUnreliable(_ app: String) {
        unreliableApps.insert(app)
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: unreliableApps.map { ($0, build) }), forKey: "unreliableApps")
    }

    private static func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: "")
    }

    // 外部: システムは打鍵のたびに menu() を呼ぶ
    private lazy var statsItem = Self.actionItem("", #selector(showStats(_:)))
    private lazy var predictItem = Self.actionItem("入力候補を予測する", #selector(togglePrediction(_:)))
    private lazy var proofreadItem = Self.actionItem("誤変換や脱字の修正を提案する", #selector(toggleProofread(_:)))
    private lazy var mixedItem = Self.actionItem("日本語入力中に英単語を自動判別する", #selector(toggleMixed(_:)))
    private lazy var spacingItem = Self.actionItem("英数字と日本語の間にスペースを入れる", #selector(toggleSpacing(_:)))
    private lazy var pauseItem = Self.actionItem("学習を一時停止", #selector(toggleLearning(_:)))
    private lazy var writingItem = Self.actionItem("入力内容をこの Mac に記録する", #selector(toggleWritingLog(_:)))
    private lazy var inputMenu: NSMenu = {
        let menu = NSMenu(title: "Tsumugi")
        menu.items = [
            statsItem, predictItem, proofreadItem, spacingItem, mixedItem, pauseItem,
            Self.actionItem("学習した内容をすべて消去…", #selector(forgetAll(_:))),
            writingItem,
            Self.actionItem("記録した文章を消去…", #selector(eraseWritingLog(_:))),
            Self.actionItem("Tsumugi について…", #selector(showAbout(_:))),
        ]
        return menu
    }()

    override func menu() -> NSMenu! {
        let engine = Engine.shared
        let stats = engine.userModel.stats
        statsItem.title = "覚えた変換 \(stats.words) 件"
        predictItem.state = engine.predictionEnabled ? .on : .off
        proofreadItem.state = engine.proofreadEnabled ? .on : .off
        spacingItem.state = engine.autoSpacingEnabled ? .on : .off
        mixedItem.state = engine.mixedInputEnabled ? .on : .off
        pauseItem.state = engine.learningPaused ? .on : .off
        writingItem.state = engine.writingLogEnabled ? .on : .off
        return inputMenu
    }

    @objc func showStats(_ sender: Any?) {}

    // 外部: 同梱の変換モデルと基盤モデルは CC BY-SA 4.0 で、作者とライセンスの表示を求める
    @objc func showAbout(_ sender: Any?) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let alert = NSAlert()
        alert.messageText = "Tsumugi \(version)"
        alert.informativeText = """
        ローカル LLM を内蔵した日本語入力メソッド。入力内容はこの Mac の外に送られません。
        MIT License · https://github.com/Anieca/tsumugi

        同梱しているデータとソフトウェア
        ・辞書: Mozc OSS 辞書 (Google, BSD 3-Clause。IPAdic 由来のデータを含む)
        ・変換モデル: zenz-v3.2-small (Keita Miwa, CC BY-SA 4.0)
          基盤モデル ku-nlp/gpt2-small-japanese-char (CC BY-SA 4.0)
        ・推論: llama.cpp (MIT)
        詳細はアプリ内の NOTICE.md を参照してください。
        """
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "GitHub を開く")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn, let url = URL(string: "https://github.com/Anieca/tsumugi") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func togglePrediction(_ sender: Any?) {
        Engine.shared.predictionEnabled.toggle()
        session?.predictionEnabled = Engine.shared.predictionEnabled
        session?.mixed = Engine.shared.mixedSegmenter
    }

    @objc func toggleProofread(_ sender: Any?) {
        session?.observation?.end(.expired)
        Engine.shared.proofreadEnabled.toggle()
        proofGeneration.advance()
        correction = nil
        assistPanel.hide()
    }

    @objc func toggleMixed(_ sender: Any?) {
        Engine.shared.mixedInputEnabled.toggle()
        session?.mixed = Engine.shared.mixedSegmenter
    }

    @objc func toggleSpacing(_ sender: Any?) {
        Engine.shared.autoSpacingEnabled.toggle()
        session?.autoSpacing = Engine.shared.autoSpacingEnabled
        render()
    }

    @objc func toggleLearning(_ sender: Any?) {
        Engine.shared.learningPaused.toggle()
    }

    @objc func toggleWritingLog(_ sender: Any?) {
        let engine = Engine.shared
        if engine.writingLogEnabled { engine.writingLogEnabled = false; return }
        let alert = NSAlert()
        alert.messageText = "入力内容をこの Mac に記録しますか？"
        alert.informativeText = """
        入力した文字、削除キーを押した回数、修正前後の文字列を、時刻、アプリの ID、Tsumugi のバージョンとともに保存します。改行の直前や入力先を離れたときには、カーソル直前の文章も最大 300 文字まで保存します。

        先読みや修正の採用、候補操作、変換時間も日別・アプリ別・バージョン別に集計します。
        保存先は ~/Library/Application Support/Tsumugi/writing/ です。外部には送信しません。
        パスワード欄と除外対象のアプリでは記録しません。その他の入力欄では機密情報も記録される場合があります。
        """
        alert.addButton(withTitle: "記録する")
        alert.addButton(withTitle: "キャンセル")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { engine.writingLogEnabled = true }
    }

    @objc func eraseWritingLog(_ sender: Any?) {
        let log = Engine.shared.writingLog
        let alert = NSAlert()
        alert.messageText = "記録した文章を消去しますか？"
        alert.informativeText = "この Mac に保存した入力記録 (\(ByteCountFormatter.string(fromByteCount: Int64(log.size), countStyle: .file))) を削除します。この操作は取り消せません。学習データは残ります。"
        alert.addButton(withTitle: "消去")
        alert.addButton(withTitle: "キャンセル")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { log.eraseAll() }
    }

    @objc func forgetAll(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "学習した内容をすべて消去しますか？"
        alert.informativeText = "変換、言い回し、英単語の学習データを削除します。この操作は取り消せません。記録した文章は残ります。"
        alert.addButton(withTitle: "消去")
        alert.addButton(withTitle: "キャンセル")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            Engine.shared.userModel.forgetAll()
            Engine.shared.latinLexicon.forgetAll()
        }
    }
}

final class ProofreadGeneration {
    private let lock = NSLock()
    private var stored = 0

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    @discardableResult
    func advance() -> Int {
        lock.lock(); defer { lock.unlock() }
        stored += 1
        return stored
    }
}

enum ContextProbe {
    private static let enabled = UserDefaults.standard.bool(forKey: "ContextProbe")
    private static let url = UserModel.defaultURL().deletingLastPathComponent().appendingPathComponent("context-probe.log")

    static func record(app: String?, location: Int, read: Int?) {
        guard enabled else { return }
        let loc = location == NSNotFound ? "不明" : String(location)
        trace("\(app ?? "?")\t位置 \(loc)\t\(read.map { "\($0) 字" } ?? "読めず")")
    }

    static func keyKindWithoutCharacter(_ key: Key) -> String {
        if case .char = key { return "文字" }
        return String(describing: key)
    }

    static func trace(_ message: String) {
        guard enabled else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date()))\t\(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }
}
