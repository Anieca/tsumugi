import TsumugiSpec.Session
import TsumugiSpec.Proofs

/-!
# Session について証明した性質

1. `handled_when_busy`: 入力中・候補選択中は、どのキーもアプリに渡さない (入力中の文字が漏れない・消えない)。
2. `commit_only_explicit`: 確定するのは Enter と `commitAll` (入力先の切り替えなど) だけ。
   Space・矢印・英数・Esc・Backspace・文字キーで勝手に確定することはない。
3. `inv_run`: どの操作列のあとでも、候補選択中は「残しておいた変換」が画面の外に隠れていない。
   何も入力していないときは、残しておいた変換も打ちかけもない。
4. `enter_commits_shown`: 候補選択中に Enter で確定するのは、画面に見えていた読みそのもの。
   `enter_commits_shown_composing`: 入力中に Enter で確定するのは、見えていた読みの打ちかけ (n など) をかなにしたもの。
5. `escape_keeps_shown`: 候補選択中に Esc・Backspace で入力中に戻っても、見えていた読みはなくならない。

3〜5 は、以前の実装では成り立たなかった。「kyou」Space「ha」と打ってカタカナキーを押すと、
画面には「ハ」だけが出るのに Enter では「今日ハ」が確定し (隠れた「今日」)、Esc では「今日」が消えていた。
入力中のひらがな・カタカナ・英数キーでも、残しておいた変換を前の文節として見せるように直した。
-/

namespace Tsumugi
open Session

/-! ## Composer についての補題 -/

theorem Composer.flush_kana (c : Composer) :
    c.flush.kana = c.kana ++ (if c.pending = ['n'] then ['ん'] else c.pending) := by
  unfold Composer.flush
  split
  · next h => simp [Composer.kana, Composer.emit, h]
  · next h => simp [Composer.kana, h, List.flatMap_map]

theorem Composer.flush_of_pending_nil {c : Composer} (h : c.pending = []) :
    c.flush.kana = c.kana ∧ c.flush.pending = [] ∧ c.flush.units = c.units := by
  have := Composer.flush_kana c
  simp [h] at this
  refine ⟨this, flush_pending c, ?_⟩
  unfold Composer.flush; simp [h]

theorem Composer.setDirect_of_pending_nil {c : Composer} (b : Bool) (h : c.pending = []) :
    (c.setDirect b).kana = c.kana ∧ (c.setDirect b).pending = [] ∧ (c.setDirect b).units = c.units := by
  have hf := Composer.flush_of_pending_nil h
  unfold Composer.setDirect
  split
  · exact ⟨rfl, h, rfl⟩
  · split
    · exact ⟨hf.1, hf.2.1, hf.2.2⟩
    · exact ⟨rfl, h, rfl⟩

/-! ## 不変条件 -/

/-- 何も入力していないときは残しておいた変換も打ちかけもなく、候補選択中は残しておいた変換が隠れていない
(候補選択中の読みは、選択に入る前の held といま打った分のかな)。 -/
def Inv (s : Session) : Prop :=
  (s.mode = .idle → s.held = [] ∧ compEmpty s.comp = true) ∧
  (s.mode = .selecting → s.held = [] ∧ s.sel = s.heldBefore ++ s.comp.kana ∧ s.comp.pending = [])

theorem refresh_inv (s : Session) (h : s.mode = .composing) : Inv (refresh s) := by
  unfold refresh
  split
  · next he =>
    split
    · next hh => exact ⟨fun _ => ⟨by simpa using hh, he⟩, fun h' => by simp at h'⟩
    · exact ⟨fun h' => by simp at h', fun h' => by simp at h'⟩
  · exact ⟨fun h' => by simp [h] at h', fun h' => by simp [h] at h'⟩

theorem commit_inv (s : Session) (r : List Char) : Inv (s.commit r).s :=
  ⟨fun _ => ⟨rfl, by simp [Session.commit, Composer.clear, compEmpty]⟩, fun h => by simp [Session.commit] at h⟩

theorem enterSelecting_inv (s : Session) (h : s.comp.pending = []) : Inv s.enterSelecting :=
  ⟨fun h' => by simp [enterSelecting] at h', fun _ => ⟨rfl, rfl, h⟩⟩

theorem finalize_pending (s : Session) : s.finalize.comp.pending = [] := flush_pending _

theorem composing_inv (s : Session) (hm : s.mode = .composing) : Inv s :=
  ⟨fun h => by simp [hm] at h, fun h => by simp [hm] at h⟩

theorem step_inv (s : Session) (o : SOp) (out : Out) (hi : Inv s) (h : s.step o = some out) :
    Inv out.s := by
  cases o with
  | key k =>
    cases hm : s.mode with
    | idle =>
      simp only [step, hm, Option.some.injEq] at h; subst h
      unfold onIdle
      split
      · exact hi
      · split
        · exact refresh_inv _ rfl
        · exact hi
    | composing =>
      simp only [step, hm] at h
      have hc : ∀ t : Session, t.mode = s.mode → Inv (refresh t) := fun t ht => refresh_inv t (ht.trans hm)
      have hsel : Inv s.finalize.enterSelecting := enterSelecting_inv _ (finalize_pending _)
      cases k with
      | char c => simp only [onComposing, Option.some.injEq] at h; subst h; exact hc _ rfl
      | backspace =>
        simp only [onComposing] at h
        split at h
        · simp at h
        · simp only [Option.some.injEq] at h; subst h; exact hc _ rfl
      | enter => simp only [onComposing, Option.some.injEq] at h; subst h; exact commit_inv _ _
      | escape => simp only [onComposing, Option.some.injEq] at h; subst h; exact hc _ rfl
      | space | shiftSpace =>
        simp only [onComposing] at h
        split at h <;> simp only [Option.some.injEq] at h <;> subst h
        · exact hc _ rfl
        · exact hsel
      | down | left | right | shiftLeft | shiftRight =>
        simp only [onComposing, Option.some.injEq] at h; subst h; exact hsel
      | hiragana | katakana | latin =>
        simp only [onComposing, Option.some.injEq] at h; subst h
        show Inv s.finalize.transliterate
        unfold transliterate
        split
        · exact composing_inv _ hm
        · exact hsel
      | tab | up => simp only [onComposing, Option.some.injEq] at h; subst h; exact hi
    | selecting =>
      simp only [step, hm, Option.some.injEq] at h; subst h
      cases k <;> simp only [onSelecting]
      all_goals first
        | exact hi
        | exact commit_inv _ _
        | exact refresh_inv _ rfl
        | (split
           · exact hi
           · exact refresh_inv _ rfl)
  | direct b =>
    simp only [step] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact hi
    · simp only [Option.some.injEq] at h; subst h
      show Inv (if _ then _ else _)
      split
      · next hc => exact refresh_inv _ (by simpa using hc)
      · refine ⟨fun hm => ?_, fun hm => ?_⟩
        · have ⟨hh, he⟩ := hi.1 hm
          simp only [compEmpty, Bool.and_eq_true, List.isEmpty_iff] at he
          have hs := Composer.setDirect_of_pending_nil b he.2
          exact ⟨hh, by simp [compEmpty, hs.2.1, hs.2.2, he.1]⟩
        · have ⟨hh, hsel, hp⟩ := hi.2 hm
          have hs := Composer.setDirect_of_pending_nil b hp
          exact ⟨hh, by simp [hs.1, hsel], hs.2.1⟩
  | commitAll =>
    simp only [step] at h
    cases hm : s.mode <;> simp only [hm, Option.some.injEq] at h <;> subst h
    · exact hi
    · exact commit_inv _ _
    · exact commit_inv _ _

theorem foldl_inv (ops : List SOp) : ∀ (s0 s : Session), Inv s0 →
    ops.foldlM (fun s o => (s.step o).map (·.s)) s0 = some s → Inv s := by
  induction ops with
  | nil => intro s0 s h0 h; simp at h; subst h; exact h0
  | cons o os ih =>
    intro s0 s h0 h
    simp only [List.foldlM_cons] at h
    cases hs : s0.step o with
    | none => simp [hs] at h
    | some out =>
      simp only [hs, Option.map_some] at h
      exact ih _ _ (step_inv s0 o out h0 hs) h

/-- どの操作列のあとでも不変条件が成り立つ。 -/
theorem inv_run (ops : List SOp) (s : Session) (h : runSession ops = some s) : Inv s :=
  foldl_inv ops {} s ⟨fun _ => ⟨rfl, rfl⟩, fun h => by simp at h⟩ h

/-! ## 性質 -/

/-- 入力中・候補選択中は、どのキーもアプリに渡さない。 -/
theorem handled_when_busy (s : Session) (k : Key) (out : Out) (hm : s.mode ≠ .idle)
    (h : s.step (.key k) = some out) : out.handled = true := by
  cases hmode : s.mode with
  | idle => exact absurd hmode hm
  | composing =>
    simp only [step, hmode] at h
    cases k <;> simp only [onComposing] at h
    all_goals (repeat' split at h) <;> simp only [Option.some.injEq, reduceCtorEq] at h <;> subst h <;> rfl
  | selecting =>
    simp only [step, hmode, Option.some.injEq] at h; subst h
    cases k <;> simp only [onSelecting]
    all_goals (repeat' split) <;> rfl

/-- 確定するのは Enter と commitAll だけ。 -/
theorem commit_only_explicit (s : Session) (o : SOp) (out : Out) (h : s.step o = some out)
    (hc : out.commit ≠ none) : o = .key .enter ∨ o = .commitAll := by
  cases o with
  | commitAll => exact Or.inr rfl
  | direct b =>
    simp only [step] at h
    split at h <;> simp only [Option.some.injEq] at h <;> subst h <;> simp at hc
  | key k =>
    cases k
    case enter => exact Or.inl rfl
    all_goals exfalso
    all_goals cases hm : s.mode <;> simp only [step, hm, Option.some.injEq] at h
    all_goals first
      | (subst h; simp only [onIdle] at hc; repeat' split at hc) <;> simp at hc
      | (subst h; simp only [onSelecting] at hc; repeat' split at hc) <;> simp at hc
      | (simp only [onComposing] at h; repeat' split at h) <;>
          simp only [Option.some.injEq, reduceCtorEq] at h <;> subst h <;> simp at hc

/-- 候補選択中に Enter で確定するのは、画面に見えていた読みそのもの。 -/
theorem enter_commits_shown (s : Session) (out : Out) (hi : Inv s) (hm : s.mode = .selecting)
    (h : s.step (.key .enter) = some out) :
    out.commit = if s.shown.isEmpty then none else some s.shown := by
  simp only [step, hm, onSelecting, Option.some.injEq] at h; subst h
  simp [Session.commit, shown, hm, (hi.2 hm).1]

/-- 入力中に Enter で確定するのは、見えていた読みの打ちかけをかなにしたもの。 -/
theorem enter_commits_shown_composing (s : Session) (out : Out) (hm : s.mode = .composing)
    (h : s.step (.key .enter) = some out) :
    let r := s.held ++ s.comp.kana ++ (if s.comp.pending = ['n'] then ['ん'] else s.comp.pending)
    out.commit = if r.isEmpty then none else some r := by
  simp only [step, hm, onComposing, Option.some.injEq] at h; subst h
  simp [Session.commit, finalize, Composer.flush_kana]

/-- 候補選択中に Esc・Backspace で入力中に戻っても、見えていた読みはなくならない。 -/
theorem escape_keeps_shown (s : Session) (k : Key) (out : Out) (hi : Inv s) (hm : s.mode = .selecting)
    (hk : k = .escape ∨ k = .backspace) (h : s.step (.key k) = some out) : out.s.shown = s.shown := by
  have ⟨_, hsel, hp⟩ := hi.2 hm
  have h' : out.s = refresh { s with mode := .composing, held := s.heldBefore, sel := [] } := by
    rcases hk with rfl | rfl <;>
      (simp only [step, hm, onSelecting, Option.some.injEq] at h; subst h; rfl)
  rw [h']
  unfold refresh
  split
  · next he =>
    simp only [compEmpty, Bool.and_eq_true, List.isEmpty_iff] at he
    have hk0 : s.comp.kana = [] := by simp [Composer.kana, he.1]
    split
    · next hh => simp_all [shown]
    · simp [shown, hm, hsel, hk0, he.2]
  · simp [shown, hm, hsel, hp]

/-! ## 直した振る舞いの例 -/

def keys (str : String) : List SOp := str.toList.map (.key ∘ .char)

/-- 「kyou」Space「ha」と打ってカタカナキーを押すと、残しておいた「きょう」も見えたまま候補選択になる。 -/
theorem translit_shows_held :
    ((runSession (keys "kyou" ++ [.key .space] ++ keys "ha" ++ [.key .katakana])).map Session.shown)
      = some "きょうは".toList := by
  native_decide

/-- そこで Esc を押しても「きょう」は消えない。 -/
theorem translit_escape_keeps_held :
    ((runSession (keys "kyou" ++ [.key .space] ++ keys "ha" ++ [.key .katakana, .key .escape])).map Session.shown)
      = some "きょうは".toList := by
  native_decide

end Tsumugi
