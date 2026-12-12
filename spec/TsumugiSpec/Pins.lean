/-!
# 英字の区間の指定 (pins) のモデル

`Sources/TsumugiCore/Session.swift` のうち、日本語モードのまま打った英単語の「ここは英字」という指定の出し入れを写したもの。
指定は打鍵列の中の区間 `[lo, hi)` で、英数キー (`pinTail`) と、かなの文節に出す英字の候補 (`addLatinOptions` / `select`)
の 2 つの経路で足される。切り分けと変換の結果は辞書に依るので持たず、指定だけを追う
(切り分けは打鍵列と指定だけで決まる: `MixedSegmenter.plan(raw:pins:final:)`)。

証明した性質:

1. `choose_eq_latin`: 区間 r を候補で選んだ状態と、同じ r を英数キーで指定してから候補選択に入った状態は、指定が同じ。
   切り分けは打鍵列と指定だけで決まるので、文節も同じになり、確定すれば同じ重みで覚える (指定した語は重み 2)。
2. `escape_restores`: 候補選択に入ってから英字の候補をいくつ選んでも、Esc で入力中に戻れば、指定は選択に入る前に戻る。
3. `choose_replaces`: 同じ候補の一覧の中で選び直すと、前に選んだ英字の候補の指定は残らない (最後に選んだものだけが効く)。
4. `choose_keeps_others`: 英字の候補を選んでも、その区間と重ならない指定 (英数キーで指定した別の語) は残る。

期待値は書き出さない。どの区間が候補に出るかは辞書と単語表で決まり、このモデルでは決まらないため。
実装との突き合わせは `LatinFallbackTests.testChoosingEqualsLatinKey` が実際の打鍵で行う。
-/

namespace Tsumugi.Pins

/-- 打鍵列の中の区間 `[lo, hi)`。 -/
abbrev Span := Nat × Nat

def overlaps (a b : Span) : Bool := a.1 < b.2 && b.1 < a.2

inductive Mode where
  | composing | selecting
  deriving Repr, BEq, DecidableEq

structure St where
  mode : Mode := .composing
  /-- いま打った分の打鍵の数。 -/
  len : Nat := 0
  /-- 英字だと指定された区間 (`pins`)。 -/
  pins : List Span := []
  /-- 候補選択に入る前の指定 (`pinsBeforeSelecting`)。 -/
  before : List Span := []
  /-- 候補を読み込んだときの指定 (`candidateBase.pins`)。候補を選ぶたびに、ここから選び直す。 -/
  base : List Span := []
  deriving Repr, BEq, DecidableEq

inductive Op where
  /-- 文字を打つ。候補選択中なら、選んだ変換を残して入力中に戻り、新しい打鍵列をはじめる (`holdSelection`)。 -/
  | char
  | backspace
  /-- 英数キーで、末尾 `[lo, len)` を英単語に指定する (`pinTail`。続けて押したときの語のはじまりの選び直しも同じ形)。 -/
  | latin (lo : Nat)
  /-- 候補選択に入る (`enterSelecting`)。 -/
  | space
  /-- かなの文節に出した英字の候補 (区間 r を指定するもの) を選ぶ。 -/
  | choose (r : Span)
  /-- ほかの候補を選ぶ。 -/
  | chooseOther
  /-- ほかの文節に移る・文節を伸び縮みさせる (候補を読み込み直す)。 -/
  | move
  | escape
  deriving Repr, BEq, DecidableEq

namespace St

def step (s : St) : Op → St
  | .char =>
    match s.mode with
    | .composing => { s with len := s.len + 1 }
    | .selecting => { mode := .composing, len := 1 }
  | .backspace =>
    match s.mode with
    | .composing => { s with len := s.len - 1, pins := s.pins.filter (·.2 ≤ s.len - 1) }
    | .selecting => { s with mode := .composing, pins := s.before }
  | .latin lo =>
    match s.mode with
    | .composing => if lo < s.len then { s with pins := s.pins.filter (·.2 < s.len) ++ [(lo, s.len)] } else s
    | .selecting => s
  | .space =>
    match s.mode with
    | .composing => { s with mode := .selecting, before := s.pins, base := s.pins }
    | .selecting => s
  | .choose r =>
    match s.mode with
    | .selecting => { s with pins := s.base.filter (!overlaps · r) ++ [r] }
    | .composing => s
  | .chooseOther =>
    match s.mode with
    | .selecting => { s with pins := s.base }
    | .composing => s
  | .move =>
    match s.mode with
    | .selecting => { s with base := s.pins }
    | .composing => s
  | .escape =>
    match s.mode with
    | .composing => { mode := .composing }
    | .selecting => { s with mode := .composing, pins := s.before }

def run (s : St) (ops : List Op) : St := ops.foldl step s

/-- 文字を k 回打つ。 -/
def chars (s : St) : Nat → St
  | 0 => s
  | k + 1 => (s.chars k).step .char

end St

open St

theorem chars_composing (s : St) (h : s.mode = .composing) (k : Nat) :
    (s.chars k).mode = .composing ∧ (s.chars k).pins = s.pins ∧ (s.chars k).len = s.len + k := by
  induction k with
  | zero => exact ⟨h, rfl, rfl⟩
  | succ k ih =>
    obtain ⟨hm, hp, hl⟩ := ih
    refine ⟨?_, ?_, ?_⟩ <;> simp only [chars, step, hm, hp, hl] <;> omega

theorem space_of_composing (t : St) (h : t.mode = .composing) :
    (t.step .space).mode = .selecting ∧ (t.step .space).pins = t.pins ∧ (t.step .space).base = t.pins := by
  simp [step, h]

theorem choose_of_selecting (t : St) (h : t.mode = .selecting) (r : Span) :
    (t.step (.choose r)).pins = t.base.filter (!overlaps · r) ++ [r] := by
  simp [step, h]

/-- 区間 r = [lo, hi) を候補で選ぶのと、同じ r を英数キーで指定してから候補選択に入るのは、指定が同じ。
前提: それまでの指定はどれも r より前にある (英数キーは末尾にしか指定できないので、同じ r にできるのはこのとき)。 -/
theorem choose_eq_latin (P : List Span) (lo hi k : Nat) (hlt : lo < hi) (hP : ∀ p ∈ P, p.2 ≤ lo) :
    let s : St := { len := hi, pins := P }
    (((s.step (.latin lo)).chars k).step .space).pins
      = (((s.chars k).step .space).step (.choose (lo, hi))).pins := by
  intro s
  have hs : s.mode = .composing := rfl
  -- 英数キーの側: それまでの指定は末尾より前で終わるので残り、[lo, hi) が足される
  have hkeep : P.filter (·.2 < hi) = P := List.filter_eq_self.mpr fun p hp => by
    have := hP p hp; simp; omega
  have hl : (s.step (.latin lo)).mode = .composing ∧ (s.step (.latin lo)).pins = P ++ [(lo, hi)] := by
    simp [step, s, hlt, hkeep]
  have hA := chars_composing (s.step (.latin lo)) hl.1 k
  have hA' := space_of_composing _ hA.1
  -- 候補の側: それまでの指定は r と重ならないので残り、r が足される
  have hB := chars_composing s hs k
  have hB' := space_of_composing _ hB.1
  have hfilter : P.filter (!overlaps · (lo, hi)) = P := List.filter_eq_self.mpr fun p hp => by
    have := hP p hp; simp [overlaps]; omega
  rw [hA'.2.1, hA.2.1, hl.2, choose_of_selecting _ hB'.1, hB'.2.2, hB.2.1]
  show P ++ [(lo, hi)] = P.filter (!overlaps · (lo, hi)) ++ [(lo, hi)]
  rw [hfilter]

/-- 候補選択中の、英字の候補を選ぶ・ほかの候補を選ぶ・文節を移る、のどれか。 -/
def selectionOp : Op → Bool
  | .choose _ | .chooseOther | .move => true
  | _ => false

theorem run_selection (s : St) (h : s.mode = .selecting) (ops : List Op) (hops : ∀ o ∈ ops, selectionOp o) :
    (s.run ops).mode = .selecting ∧ (s.run ops).before = s.before := by
  induction ops generalizing s with
  | nil => exact ⟨h, rfl⟩
  | cons o os ih =>
    have ho := hops o (by simp)
    have hrest := fun o' h' => hops o' (List.mem_cons_of_mem _ h')
    have hstep : (s.step o).mode = .selecting ∧ (s.step o).before = s.before := by
      cases o <;> simp [selectionOp] at ho <;> simp [step, h]
    have := ih (s.step o) hstep.1 hrest
    exact ⟨this.1, this.2.trans hstep.2⟩

/-- 候補選択に入ってから何を選んでも、Esc で戻れば指定は選択に入る前のまま。 -/
theorem escape_restores (s : St) (h : s.mode = .composing) (ops : List Op) (hops : ∀ o ∈ ops, selectionOp o) :
    (((s.step .space).run ops).step .escape).pins = s.pins ∧
    (((s.step .space).run ops).step .escape).mode = .composing := by
  have hsel : (s.step .space).mode = .selecting := by simp [step, h]
  have hr := run_selection (s.step .space) hsel ops hops
  have hb : (s.step .space).before = s.pins := by simp [step, h]
  generalize ht : (s.step .space).run ops = t at hr
  have hesc : (t.step .escape).pins = t.before ∧ (t.step .escape).mode = .composing := by simp [step, hr.1]
  rw [hesc.1, hr.2, hb]
  exact ⟨rfl, hesc.2⟩

/-- 同じ候補の一覧で選び直すと、前に選んだ英字の候補の指定は残らない。 -/
theorem choose_replaces (s : St) (h : s.mode = .selecting) (r₁ r₂ : Span) :
    ((s.step (.choose r₁)).step (.choose r₂)).pins = (s.step (.choose r₂)).pins ∧
    ((s.step (.choose r₁)).step .chooseOther).pins = s.base := by
  simp [step, h]

/-- 英字の候補を選んでも、その区間と重ならない指定は残る。 -/
theorem choose_keeps_others (s : St) (h : s.mode = .selecting) (r p : Span) (hp : p ∈ s.base) (hno : overlaps p r = false) :
    p ∈ (s.step (.choose r)).pins := by
  simp [step, h, hp, hno]

end Tsumugi.Pins
