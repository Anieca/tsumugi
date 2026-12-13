import TsumugiSpec

/-!
Lean のモデルから、Swift の実装と突き合わせる期待値 (JSON) を書き出す。

    lake exe gen-vectors composer > vectors/composer.json
    lake exe gen-vectors session > vectors/session.json

乱数の種は固定なので、モデルが変わらない限り出力は変わらない。
-/

open Tsumugi

def jsonStr (s : String) : String :=
  "\"" ++ s.foldl (fun acc c => acc ++ match c with
    | '"' => "\\\""
    | '\\' => "\\\\"
    | c => c.toString) "" ++ "\""

def jsonChars (cs : List Char) : String := jsonStr (String.ofList cs)

def opName : Op → String
  | .key c => c.toString
  | .backspace => "<bs>"
  | .flush => "<flush>"
  | .direct true => "<direct>"
  | .direct false => "<kana>"
  | .clear => "<clear>"

/-- 線形合同法 (再現できれば十分)。 -/
structure Rng where
  s : UInt64

def Rng.next (r : Rng) (n : Nat) : Nat × Rng :=
  let s := r.s * 6364136223846793005 + 1442695040888963407
  (((s >>> 33).toNat) % n, ⟨s⟩)

/-- ローマ字になりやすい文字を多めに、大文字・数字・記号も混ぜる。 -/
def alphabet : List Char :=
  ("aiueoaiueoaiueokstnhmyrwgzdbpkstnhmyrwgzdbpnnnfjvcqlxkkssttyyhh".toList) ++
  "AKST".toList ++ "0123".toList ++ ",.-'/!?[]\"#\\%(:~ ".toList

def genOp (r : Rng) : Op × Rng :=
  let (k, r) := r.next 100
  if k < 72 then
    let (i, r) := r.next alphabet.length
    (.key (alphabet.getD i 'a'), r)
  else if k < 86 then (.backspace, r)
  else if k < 92 then (.flush, r)
  else if k < 95 then (.direct true, r)
  else if k < 98 then (.direct false, r)
  else (.clear, r)

def genOps (r : Rng) : Nat → List Op × Rng
  | 0 => ([], r)
  | n + 1 =>
    let (o, r) := genOp r
    let (os, r) := genOps r n
    (o :: os, r)

/-- 1 件ぶん: 操作と、各操作のあとの [かな, 打ちかけ, raw]。 -/
def caseJson (ops : List Op) : String := Id.run do
  let mut c : Composer := {}
  let mut states : List String := []
  for o in ops do
    c := c.step o
    states := states ++ ["[" ++ jsonChars c.kana ++ "," ++ jsonChars c.pending ++ "," ++ jsonChars c.raw ++ "]"]
  return "{\"ops\":[" ++ ",".intercalate (ops.map (jsonStr ∘ opName)) ++ "],\"states\":["
    ++ ",".intercalate states ++ "]}"

/-- 手で選んだ打鍵列 (README と既存テストの例、見つかった食い違い)。 -/
def handPicked : List (List Op) :=
  let s (str : String) : List Op := str.toList.map .key
  [ s "konnnichiha", s "kyouhaiitenkidesune", s "gakkou", s "sinbun" ++ [.flush],
    s "iPhone", s "3.14", s "1,000", s "2026/6/8", s "16-17", s "16:00",
    s "8-3" ++ [.backspace], s "9:4" ++ [.backspace] ++ s "5",
    s "6/8" ++ [.backspace] ++ s "ka", s "4.2" ++ [.backspace], s "7,5" ++ [.backspace], s "50%", s "ds" ++ [.backspace] ++ s "e",
    s "kya" ++ [.backspace], s "dsA" ++ [.backspace, .backspace] ++ s "a",
    s "ds" ++ [.direct true] ++ s "x" ++ [.backspace, .backspace] ++ s "a",
    s "AB" ++ [.backspace] ++ s "c", s "Apple" ++ [.backspace] ++ s "a",
    s "ka" ++ [.direct true] ++ s "Tab" ++ [.direct false] ++ s "de" ]

def composerJson : IO Unit := do
  let mut r : Rng := ⟨20261206⟩
  let mut cases : List String := handPicked.map caseJson
  for _ in [0:600] do
    let (len, r') := r.next 16
    let (ops, r'') := genOps r' (len + 1)
    r := r''
    cases := cases ++ [caseJson ops]
  IO.println "{"
  IO.println ("\"table\":{" ++ ",".intercalate (table.reverse.map fun (k, v) =>
    jsonChars k ++ ":" ++ jsonChars v) ++ "},")
  IO.println "\"cases\":["
  IO.println (",\n".intercalate cases)
  IO.println "]}"

/-! ## Session -/

def keyName : Key → String
  | .char c => c.toString
  | .space => "<space>" | .shiftSpace => "<s-space>" | .enter => "<enter>" | .backspace => "<bs>"
  | .escape => "<esc>" | .tab => "<tab>" | .left => "<left>" | .right => "<right>" | .up => "<up>"
  | .down => "<down>" | .shiftLeft => "<s-left>" | .shiftRight => "<s-right>"
  | .hiragana => "<hira>" | .katakana => "<kata>" | .latin => "<latin>"

def sopName : SOp → String
  | .key k => keyName k
  | .direct true => "<direct>"
  | .direct false => "<kana>"
  | .commitAll => "<commit-all>"

def modeName : Mode → String
  | .idle => "idle" | .composing => "composing" | .selecting => "selecting"

def sessionChars : List Char := "aiueoaiueokstnhmyrgdbkstnhmyrgdbnnnn123,.-A".toList

def specialKeys : List Key :=
  [.space, .space, .shiftSpace, .enter, .enter, .backspace, .backspace, .backspace, .escape, .tab,
   .left, .right, .up, .down, .shiftLeft, .shiftRight, .hiragana, .katakana, .latin]

def genSOp (r : Rng) : SOp × Rng :=
  let (k, r) := r.next 100
  if k < 60 then
    let (i, r) := r.next sessionChars.length
    (.key (.char (sessionChars.getD i 'a')), r)
  else if k < 94 then
    let (i, r) := r.next specialKeys.length
    (.key (specialKeys.getD i .enter), r)
  else if k < 96 then (.direct true, r)
  else if k < 98 then (.direct false, r)
  else (.commitAll, r)

/-- 1 件ぶん: 各操作のあとの [状態, 見えている読み, 受け取ったか, 確定した読み (なければ null)]。
モデルにしない操作 (残しておいた変換を Backspace で消す) に当たったら、別の操作を引き直す。 -/
def genSession (r : Rng) (len : Nat) : List String × Rng := Id.run do
  let mut r := r
  let mut s : Session := {}
  let mut ops : List String := []
  let mut states : List String := []
  for _ in [0:len] do
    let mut tries := 0
    while tries < 20 do
      tries := tries + 1
      let (o, r') := genSOp r
      r := r'
      match s.step o with
      | none => continue
      | some out =>
        s := out.s
        ops := ops ++ [jsonStr (sopName o)]
        let c := match out.commit with | some x => jsonChars x | none => "null"
        states := states ++ ["[" ++ jsonStr (modeName s.mode) ++ "," ++ jsonChars s.shown ++ ","
          ++ toString out.handled ++ "," ++ c ++ "]"]
        break
  return (["{\"ops\":[" ++ ",".intercalate ops ++ "],\"states\":[" ++ ",".intercalate states ++ "]}"], r)

def sessionHandPicked : List (List SOp) :=
  let s (str : String) : List SOp := str.toList.map (.key ∘ .char)
  [ s "kyou" ++ [.key .space] ++ s "ha" ++ [.key .katakana, .key .enter],
    s "kyou" ++ [.key .space] ++ s "ha" ++ [.key .katakana, .key .escape, .key .enter],
    s "kyouhaiitenkidesune" ++ [.key .enter],
    s "kan" ++ [.key .enter],
    s "kan" ++ [.key .space, .key .escape, .key .enter],
    s "ka" ++ [.direct true] ++ s "Tab" ++ [.key .space, .direct false, .key .enter],
    s "nihon" ++ [.key .left, .key .shiftRight, .key .right, .key .enter],
    s "ka" ++ [.key .space] ++ s "1" ++ [.key .enter],
    s "ka" ++ [.key .space] ++ s "ki" ++ [.key .space, .key .escape, .key .escape, .key .escape] ]

def sessionCase (ops : List SOp) : String := Id.run do
  let mut s : Session := {}
  let mut names : List String := []
  let mut states : List String := []
  for o in ops do
    match s.step o with
    | none => break
    | some out =>
      s := out.s
      names := names ++ [jsonStr (sopName o)]
      let c := match out.commit with | some x => jsonChars x | none => "null"
      states := states ++ ["[" ++ jsonStr (modeName s.mode) ++ "," ++ jsonChars s.shown ++ ","
        ++ toString out.handled ++ "," ++ c ++ "]"]
  return "{\"ops\":[" ++ ",".intercalate names ++ "],\"states\":[" ++ ",".intercalate states ++ "]}"

def sessionJson : IO Unit := do
  let mut r : Rng := ⟨20261207⟩
  let mut cases : List String := sessionHandPicked.map sessionCase
  for _ in [0:400] do
    let (len, r') := r.next 24
    let (c, r'') := genSession r' (len + 1)
    r := r''
    cases := cases ++ c
  IO.println "{\"cases\":["
  IO.println (",\n".intercalate cases)
  IO.println "]}"

def main (args : List String) : IO Unit :=
  match args with
  | ["session"] => sessionJson
  | _ => composerJson
