import TsumugiSpec.Table

/-!
# Composer のモデル

`Sources/TsumugiCore/Romaji.swift` の `Composer` (打鍵 → かな + 未確定ローマ字) を写したもの。
文字列は Swift の `Character` の並びを `List Char` で表す (扱う文字はすべて 1 スカラー)。
打鍵は ASCII の印字文字だけを考える。
-/

namespace Tsumugi

structure Seg where
  kana : List Char
  raw : List Char
  /-- かなにできず英字のまま取り込んだ打鍵。後ろを消したら打ちかけに戻す。 -/
  stray : Bool := false
  punctuation : Option (List Char) := none
  deriving Repr, BEq, DecidableEq

structure Composer where
  units : List Seg := []
  pending : List Char := []
  latinMode : Bool := false
  /-- 英字入力をはじめたときの units の数。そこまで消したら英字入力を終える。 -/
  latinStart : Nat := 0
  direct : Bool := false
  deriving Repr, BEq, DecidableEq

/-- 打ち方の優先順 (Swift の `Romaji.inverse` の rank): 短いもの、c・l・x・q 以外ではじまるもの、辞書順。 -/
def rankLt (a b : List Char) : Bool :=
  let r (k : List Char) : Nat := if "clxq".toList.contains (k.headD ' ') then 1 else 0
  let rec lex : List Char → List Char → Bool
    | [], _ :: _ => true
    | x :: xs, y :: ys => x < y || (x == y && lex xs ys)
    | _, [] => false
  a.length < b.length || (a.length == b.length && (r a < r b || (r a == r b && lex a b)))

/-- かな `k` のふつうの打ち方 (Swift の `Romaji.inverse`)。 -/
def inverseKey (k : List Char) : Option (List Char) :=
  table.foldl (fun best (key, v) =>
    if v == k && key != ['n', '\''] && key != ['x', 'n'] then
      match best with
      | none => some key
      | some b => if rankLt key b then some key else best
    else best) none

namespace Composer

def kana (c : Composer) : List Char := c.units.flatMap (·.kana)
def raw (c : Composer) : List Char := c.units.flatMap (·.raw) ++ c.pending

def emit (c : Composer) (k r : List Char) : Composer := { c with units := c.units ++ [⟨k, r, false, none⟩] }

/-- 先頭から最長一致で切り出す。`some (n, k)` は長さ `n + 1` の接頭辞が `k` になること。 -/
def longestMatch (p : List Char) : Nat → Option (Nat × List Char)
  | 0 => none
  | n + 1 => match lookup (p.take (n + 1)) with
    | some k => some (n, k)
    | none => longestMatch p n

/-- Swift の `resolve()`。打ちかけ `p` をかなにできるところまでかなにする。 -/
def resolve (us : List Seg) : List Char → List Seg × List Char
  | [] => (us, [])
  | first :: rest =>
    if isPrefix (first :: rest) then (us, first :: rest)
    else match lookup (first :: rest) with
    | some k => (us ++ [⟨k, first :: rest, false, none⟩], [])
    | none =>
      match rest with
      | [] => if isPrefix [first] then (us, [first]) else resolve (us ++ [⟨[first], [first], true, none⟩]) []
      | second :: tail =>
        if first = 'n' && !"aiueoyn'".toList.contains second then
          resolve (us ++ [⟨['ん'], ['n'], false, none⟩]) (second :: tail)
        else if first = second && first.isLower && !"aiueon".toList.contains first then
          resolve (us ++ [⟨['っ'], [first], false, none⟩]) (second :: tail)
        else match longestMatch (first :: second :: tail) (tail.length + 1) with
          | some (n, k) =>
            resolve (us ++ [⟨k, (first :: second :: tail).take (n + 1), false, none⟩]) ((first :: second :: tail).drop (n + 1))
          | none => resolve (us ++ [⟨[first], [first], true, none⟩]) (second :: tail)
  termination_by p => p.length
  decreasing_by all_goals (simp [List.length_drop]; try omega)

def flush (c : Composer) : Composer :=
  let c := if c.pending = ['n'] then { c.emit ['ん'] ['n'] with pending := [] } else c
  { c with units := c.units ++ c.pending.map (fun ch => ⟨[ch], [ch], false, none⟩), pending := [] }

/-- 大文字ではじめた英字入力で、そのまま取り込む文字。 -/
def latinChar (ch : Char) : Bool := ch.isAlpha || ch.isDigit || [' ', '\'', '.', '-'].contains ch

/-- 数字に挟まれた記号は半角で表示し、右の数字を消したら元の表記に戻す。 -/
def isNumericSeparator (last prev : Seg) : Bool :=
  (last.raw = ['.'] || last.raw = [','] || last.raw = ['/']) && last.kana != last.raw
    && (match prev.kana with | [d] => d.isDigit | _ => false)

def fixNumericSeparator (us : List Seg) : List Seg :=
  match us.reverse with
  | last :: prev :: _ =>
    if isNumericSeparator last prev then
      us.dropLast ++ [{ last with kana := last.raw, punctuation := some last.kana }]
    else us
  | _ => us

/-- 大文字を打ったら英字入力をはじめる (すでに英字入力ならはじめの位置はそのまま)。 -/
def startLatin (c : Composer) : Composer :=
  { c.flush with latinMode := true, latinStart := if c.latinMode then c.latinStart else c.flush.units.length }

/-- 直接入力でも大文字でもないときの 1 打鍵。 -/
def inputCore (c : Composer) (ch : Char) : Composer :=
  if c.latinMode && latinChar ch then c.emit [ch] [ch] else
  let us := if ch.isDigit && c.pending.isEmpty then fixNumericSeparator c.units else c.units
  let r := resolve us (c.pending ++ [ch])
  { c with units := r.1, pending := r.2 }

def input (c : Composer) (ch : Char) : Composer :=
  if c.direct then c.emit [ch] [ch]
  else (if ch.isUpper then c.startLatin else c).inputCore ch

def setDirect (c : Composer) (b : Bool) : Composer :=
  if b == c.direct then c
  else if b then { c.flush with direct := true }
  else { c with direct := false, latinMode := false }

/-- 末尾の英字 (stray) を打ちかけへ戻す。units は逆順で受け取る。 -/
def reclaimRev : List Seg → List Char → List Seg × List Char
  | u :: us, p => if u.stray && isPrefix (u.raw ++ p) then reclaimRev us (u.raw ++ p) else (u :: us, p)
  | [], p => ([], p)

/-- 英字をそのまま足している間 (英字入力・直接入力) は戻さない。戻すと、あとから足す英字が打ちかけより前に入る。 -/
def reclaim (c : Composer) : Composer :=
  if c.pending = [] && !c.direct && !c.latinMode then
    let r := reclaimRev c.units.reverse []
    { c with units := r.1.reverse, pending := r.2 }
  else c

def restorePunctuation (us : List Seg) : List Seg :=
  match us.getLast? with
  | some u => match u.punctuation with
    | some k => us.dropLast ++ [{ u with kana := k, punctuation := none }]
    | none => us
  | none => us

/-- 打ちかけがあればその 1 字、なければ最後のかなを 1 字消す。 -/
def dropOne (c : Composer) : Composer :=
  if c.pending ≠ [] then { c with pending := c.pending.dropLast }
  else match c.units.getLast? with
    | none => c
    | some last =>
      let k := last.kana.dropLast
      -- 残ったかな (表のかなは 2 字までなので 1 字) は、ふつうに打った形に戻す (「きゃ」→「き」なら ki)
      { c with units := restorePunctuation c.units.dropLast ++
          (if k = [] then [] else [{ last with kana := k, raw := (inverseKey k).getD k }]) }

/-- 大文字ではじめた英字を消し終えたら、英字入力を終える。 -/
def endLatin (c : Composer) : Composer :=
  if c.latinMode && c.units.length ≤ c.latinStart then { c with latinMode := false } else c

def backspace (c : Composer) : Composer := c.dropOne.endLatin.reclaim

def clear (c : Composer) : Composer := { c with units := [], pending := [], latinMode := false }

end Composer

inductive Op where
  | key (c : Char)
  | backspace
  | flush
  | direct (on : Bool)
  | clear
  deriving Repr, BEq, DecidableEq

def Composer.step (c : Composer) : Op → Composer
  | .key ch => c.input ch
  | .backspace => c.backspace
  | .flush => c.flush
  | .direct b => c.setDirect b
  | .clear => c.clear

def run (ops : List Op) : Composer := ops.foldl Composer.step {}

end Tsumugi
