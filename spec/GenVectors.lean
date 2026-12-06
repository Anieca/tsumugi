import TsumugiSpec

/-!
Lean のモデルから、Swift の実装と突き合わせる期待値 (JSON) を書き出す。

    lake exe gen-vectors > vectors/composer.json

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
    s "iPhone", s "3.14", s "1,000", s "50%", s "ds" ++ [.backspace] ++ s "e",
    s "kya" ++ [.backspace], s "dsA" ++ [.backspace, .backspace] ++ s "a",
    s "ds" ++ [.direct true] ++ s "x" ++ [.backspace, .backspace] ++ s "a",
    s "AB" ++ [.backspace] ++ s "c", s "Apple" ++ [.backspace] ++ s "a",
    s "ka" ++ [.direct true] ++ s "Tab" ++ [.direct false] ++ s "de" ]

def main : IO Unit := do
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
