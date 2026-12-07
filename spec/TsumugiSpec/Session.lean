import TsumugiSpec.Composer

/-!
# Session のモデル

`Sources/TsumugiCore/Session.swift` のキーの扱いを写したもの。変換の結果 (表記・文節の切り方・候補) は
辞書と学習に依るので持たず、**読み** だけを追う。変換は読みを保つ (`Converter` のテストで確かめている) ので、
いま見えている文節の読み、確定した読み、状態 (入力中・候補選択中)、キーを受け取ったかは、変換の結果によらず決まる。

前提: 先読みを出さない (`predictionEnabled = false`)、英字まじりの切り分けをしない (`mixed = nil`)、LLM なし。

モデルにしないところ: 残しておいた変換 (held) を Backspace で 1 字ずつ消す動き。表記の字数に依るため。
`step` はこのとき `none` を返し、期待値の打鍵列にも含めない。
-/

namespace Tsumugi

inductive Key where
  | char (c : Char)
  | space | shiftSpace | enter | backspace | escape | tab
  | left | right | up | down | shiftLeft | shiftRight
  | hiragana | katakana | latin
  deriving Repr, BEq, DecidableEq

inductive SOp where
  | key (k : Key)
  /-- 英数の直接入力の切り替え (`setDirectInput`)。 -/
  | direct (on : Bool)
  /-- 入力先が変わるときなどに、未確定文字列をそのまま確定する (`commitAll`)。 -/
  | commitAll
  deriving Repr, BEq, DecidableEq

inductive Mode where
  | idle | composing | selecting
  deriving Repr, BEq, DecidableEq

structure Session where
  mode : Mode := .idle
  comp : Composer := {}
  /-- 候補を選んだあとに続けて打ったとき、確定せずに残した変換の読み。 -/
  held : List Char := []
  /-- 候補選択中の文節の読み (つないだもの)。 -/
  sel : List Char := []
  /-- 候補選択に入る前の held (Esc で戻すため)。 -/
  heldBefore : List Char := []
  direct : Bool := false
  deriving Repr, BEq, DecidableEq

/-- 1 回の操作の結果。 -/
structure Out where
  s : Session
  /-- キーを受け取ったか (false ならアプリに渡す)。 -/
  handled : Bool := true
  /-- 確定した読み。 -/
  commit : Option (List Char) := none

namespace Session

def compEmpty (c : Composer) : Bool := c.units.isEmpty && c.pending.isEmpty

/-- 画面に見えている文節の読み (入力中は打ちかけのローマ字も含む)。 -/
def shown (s : Session) : List Char :=
  match s.mode with
  | .idle => []
  | .composing => s.held ++ s.comp.kana ++ s.comp.pending
  | .selecting => s.sel

def refresh (s : Session) : Session :=
  if compEmpty s.comp then
    if s.held.isEmpty then { s with mode := .idle } else { s with mode := .composing }
  else s

/-- 変換・確定の前に、打ちかけのローマ字をかなにする (`finalizeLive`)。 -/
def finalize (s : Session) : Session := { s with comp := s.comp.flush }

def commit (s : Session) (r : List Char) : Out :=
  { s := { s with mode := .idle, comp := s.comp.clear, held := [], sel := [], heldBefore := [] }
    commit := if r.isEmpty then none else some r }

/-- 残しておいた変換といま打った分を、まとめて候補選択にする。 -/
def enterSelecting (s : Session) : Session :=
  { s with mode := .selecting, heldBefore := s.held, sel := s.held ++ s.comp.kana, held := [] }

/-- 入力中のひらがな・カタカナ・英数キー。いま打った分を変換し、残しておいた変換はその前の文節として見せる。 -/
def transliterate (s : Session) : Session :=
  if s.comp.kana.isEmpty then s else s.enterSelecting

def onIdle (s : Session) (k : Key) : Out :=
  if s.direct then { s := s, handled := false } else
  match k with
  | .char c => { s := refresh { s with mode := .composing, comp := s.comp.input c } }
  | _ => { s := s, handled := false }

def onComposing (s : Session) : Key → Option Out
  | .char c => some { s := refresh { s with comp := s.comp.input c } }
  | .backspace =>
    if compEmpty s.comp && !s.held.isEmpty then none
    else some { s := refresh { s with comp := s.comp.backspace } }
  | .enter => let s := s.finalize; some (s.commit (s.held ++ s.comp.kana))
  | .escape =>
    some { s := refresh { s with held := if compEmpty s.comp then [] else s.held, comp := s.comp.clear } }
  | .space | .shiftSpace =>
    if s.direct then some { s := refresh { s with comp := s.comp.input ' ' } }
    else some { s := s.finalize.enterSelecting }
  | .down | .left | .right | .shiftLeft | .shiftRight => some { s := s.finalize.enterSelecting }
  | .hiragana | .katakana | .latin => some { s := s.finalize.transliterate }
  | .tab | .up => some { s := s }

def onSelecting (s : Session) : Key → Out
  | .enter => s.commit (s.held ++ s.sel)
  | .escape | .backspace => { s := refresh { s with mode := .composing, held := s.heldBefore, sel := [] } }
  | .char c =>
    if c.isDigit && c != '0' then { s := s }
    else
      -- 選んだ変換は確定せずに残し、そのあとに続けて入力する
      { s := refresh { s with mode := .composing, held := s.sel, sel := [], comp := s.comp.clear.input c } }
  | _ => { s := s }

def step (s : Session) : SOp → Option Out
  | .key k =>
    match s.mode with
    | .idle => some (s.onIdle k)
    | .composing => s.onComposing k
    | .selecting => some (s.onSelecting k)
  | .direct b =>
    if b == s.direct then some { s := s } else
    let s := { s with direct := b, comp := s.comp.setDirect b }
    some { s := if s.mode = .composing then refresh s else s }
  | .commitAll =>
    match s.mode with
    | .idle => some { s := s }
    | .composing => let s := s.finalize; some (s.commit (s.held ++ s.comp.kana))
    | .selecting => some (s.commit (s.held ++ s.sel))

end Session

/-- 操作列を流したあとの状態 (モデルにしない操作をはさんだら none)。 -/
def runSession (ops : List SOp) : Option Session :=
  ops.foldlM (fun s o => (s.step o).map (·.s)) {}

end Tsumugi
