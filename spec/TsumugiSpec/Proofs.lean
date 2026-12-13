import TsumugiSpec.Composer

/-!
# Composer について証明した性質

1. `resolve` は必ず止まる (定義が通った時点で保証される。`termination_by` を参照)。
2. `pending_viable`: どんな操作列のあとでも、未確定のローマ字は空か、表のどれかのキーの打ちかけ。
   行き止まりの打鍵が pending に残り続けることはない。
3. `raw_eq_typed`: Backspace と取り消しを使わない限り、`raw` は打った文字の並びそのもの。
   どの打鍵も、かなにした・英字のまま取り込んだ・打ちかけで残した、のどれかで、なくならない。
4. `good_always`: どんな操作列のあとでも、英字をそのまま足している間 (大文字ではじめた英字入力・英数の直接入力) は
   打ちかけが残っていない。あとから打った英字が打ちかけより前に入ることはない。
   (以前は「dsA」⌫⌫「a」や、「ds」→ 英数 →「x」⌫⌫「a」で「a」が「d」の前に入っていた)
5. Backspace でかなを 1 字消したら、raw もそのかなのふつうの打ち方に戻す (以前は「kya」⌫ で raw が kya のままで、
   英数キーが kya を出していた)。例は `raw_after_backspace` など。
-/

namespace Tsumugi
open Composer

/-! ## 2. 未確定のローマ字は常に打ちかけ -/

def Viable (p : List Char) : Prop := p = [] ∨ isPrefix p = true

theorem isPrefix_dropLast {p : List Char} (h : isPrefix p = true) (hne : p.dropLast ≠ []) :
    isPrefix p.dropLast = true := by
  simp only [isPrefix, Bool.and_eq_true, Bool.not_eq_true', List.isEmpty_eq_false_iff,
    List.any_eq_true] at h ⊢
  obtain ⟨-, ⟨k, v⟩, hmem, hk⟩ := h
  simp only [decide_eq_true_eq, List.isPrefixOf_iff_prefix] at hk
  refine ⟨hne, ⟨k, v⟩, hmem, ?_⟩
  simp only [decide_eq_true_eq, List.isPrefixOf_iff_prefix, List.length_dropLast]
  exact ⟨by omega, (List.dropLast_prefix p).trans hk.2⟩

theorem viable_dropLast {p : List Char} (h : Viable p) : Viable p.dropLast := by
  by_cases hne : p.dropLast = []
  · exact Or.inl hne
  · rcases h with h | h
    · simp [h] at hne
    · exact Or.inr (isPrefix_dropLast h hne)

theorem resolve_viable (us : List Seg) (p : List Char) : Viable (resolve us p).2 := by
  fun_induction resolve us p <;> simp_all [Viable]

theorem reclaimRev_viable (us : List Seg) (p : List Char) (h : Viable p) :
    Viable (reclaimRev us p).2 := by
  induction us generalizing p with
  | nil => simpa [reclaimRev]
  | cons u us ih =>
    simp only [reclaimRev]
    split
    · next hc =>
      apply ih
      simp only [Bool.and_eq_true] at hc
      exact Or.inr hc.2
    · exact h

theorem flush_pending (c : Composer) : c.flush.pending = [] := by
  unfold flush; split <;> rfl

theorem flush_direct (c : Composer) : c.flush.direct = c.direct := by
  unfold flush; split <;> rfl

theorem startLatin_pending (c : Composer) : c.startLatin.pending = [] := by
  simp [startLatin, flush_pending]

theorem inputCore_viable (c : Composer) (ch : Char) (h : Viable c.pending) :
    Viable (c.inputCore ch).pending := by
  unfold inputCore
  split
  · simpa [emit]
  · exact resolve_viable _ _

theorem step_viable (c : Composer) (o : Op) (h : Viable c.pending) : Viable (c.step o).pending := by
  cases o with
  | key ch =>
    simp only [step, input]
    split
    · simpa [emit]
    · apply inputCore_viable
      split
      · simp [startLatin_pending, Viable]
      · exact h
  | backspace =>
    have h1 : Viable c.dropOne.pending := by
      unfold dropOne; split
      · exact viable_dropLast h
      · split <;> simp_all [Viable]
    have h2 : Viable c.dropOne.endLatin.pending := by
      unfold endLatin; split <;> simpa using h1
    simp only [step, backspace, reclaim]
    split
    · exact reclaimRev_viable _ _ (Or.inl rfl)
    · exact h2
  | flush => simp [step, flush_pending, Viable]
  | direct b =>
    simp only [step, setDirect]
    split
    · exact h
    · split
      · simp [flush_pending, Viable]
      · exact h
  | clear => simp [step, clear, Viable]

theorem foldl_viable (ops : List Op) (c : Composer) (h : Viable c.pending) :
    Viable (ops.foldl step c).pending := by
  induction ops generalizing c with
  | nil => exact h
  | cons o os ih => exact ih _ (step_viable c o h)

/-- どんな操作列のあとでも、未確定のローマ字は空か、表のどれかのキーの打ちかけ。 -/
theorem pending_viable (ops : List Op) : Viable (run ops).pending :=
  foldl_viable ops {} (Or.inl rfl)

/-! ## 3. Backspace なしなら raw は打った文字そのもの -/

def rawOf (us : List Seg) : List Char := us.flatMap (·.raw)

theorem resolve_raw (us : List Seg) (p : List Char) :
    rawOf (resolve us p).1 ++ (resolve us p).2 = rawOf us ++ p := by
  fun_induction resolve us p <;> simp_all [rawOf]

theorem fixNumericSeparator_raw (us : List Seg) : rawOf (fixNumericSeparator us) = rawOf us := by
  unfold fixNumericSeparator
  split
  · next last prev rest heq =>
    have hus : us = us.dropLast ++ [last] := by
      have := congrArg List.reverse heq
      simp only [List.reverse_reverse] at this
      rw [this]; simp
    split
    · conv => rhs; rw [hus]
      simp [rawOf]
    · rfl
  · rfl

theorem flush_raw (c : Composer) : c.flush.raw = c.raw := by
  unfold flush
  split
  · next h => simp [Composer.raw, emit, h]
  · simp [Composer.raw, List.flatMap_map]

/-- 表の 2 文字以上のキーは、どれも英字入力でそのまま取り込む文字ではじまる。 -/
theorem long_keys_start_latin :
    table.all (fun e => match e.1 with | c :: _ :: _ => latinChar c | _ => true) = true := by
  native_decide

theorem latinChar_of_isPrefix {ch : Char} (h : isPrefix [ch] = true) : latinChar ch = true := by
  simp only [isPrefix, Bool.and_eq_true, List.any_eq_true, decide_eq_true_eq,
    List.isPrefixOf_iff_prefix] at h
  obtain ⟨-, ⟨k, v⟩, hmem, hlen, hpre⟩ := h
  have := List.all_eq_true.mp long_keys_start_latin _ hmem
  match k, hlen, hpre with
  | c :: d :: _, _, hpre =>
    simp only [List.cons_prefix_cons] at hpre
    simpa [hpre.1] using this

theorem resolve_single_pending (us : List Seg) (ch : Char) (h : isPrefix [ch] = false) :
    (resolve us [ch]).2 = [] := by
  unfold resolve
  simp only [h, Bool.false_eq_true, ite_false]
  split
  · rfl
  · simp [resolve]

/-- 英字をそのまま足す状態 (直接入力・大文字ではじめた英字) では、打ちかけは残っていない。 -/
def Good (c : Composer) : Prop := (c.direct = true ∨ c.latinMode = true) → c.pending = []

theorem startLatin_raw (c : Composer) : c.startLatin.raw = c.raw := by
  simpa [startLatin, Composer.raw] using flush_raw c

theorem inputCore_good_raw (c : Composer) (ch : Char) (hd : c.direct = false) (hg : Good c) :
    Good (c.inputCore ch) ∧ (c.inputCore ch).raw = c.raw ++ [ch] := by
  unfold inputCore
  split
  · next hl =>
    have hp : c.pending = [] := hg (Or.inr (by simp_all))
    exact ⟨fun _ => by simpa [emit] using hp, by simp [Composer.raw, emit, hp]⟩
  · next hl =>
    refine ⟨fun hf => ?_, ?_⟩
    · have hlm : c.latinMode = true := by simp_all
      have hp : c.pending = [] := hg (Or.inr hlm)
      have hl' : latinChar ch = false := by simp_all
      simp only [hp]
      apply resolve_single_pending
      cases hq : isPrefix [ch]
      · rfl
      · simp [latinChar_of_isPrefix hq] at hl'
    · have hfix : rawOf (if (ch.isDigit && c.pending.isEmpty) = true then fixNumericSeparator c.units else c.units)
          = rawOf c.units := by split <;> simp [fixNumericSeparator_raw]
      have := resolve_raw (if (ch.isDigit && c.pending.isEmpty) = true then fixNumericSeparator c.units else c.units)
        (c.pending ++ [ch])
      simp only [Composer.raw, rawOf] at this hfix ⊢
      rw [this, hfix]; simp

theorem input_good_raw (c : Composer) (ch : Char) (hg : Good c) :
    Good (c.input ch) ∧ (c.input ch).raw = c.raw ++ [ch] := by
  unfold input
  split
  · next hd =>
    have hp := hg (Or.inl hd)
    exact ⟨fun _ => by simpa [emit] using hp, by simp [Composer.raw, emit, hp]⟩
  · next hd =>
    have hd' : c.direct = false := by simpa using hd
    split
    · have := inputCore_good_raw c.startLatin ch (by simpa [startLatin, flush_direct] using hd')
        (fun _ => startLatin_pending c)
      exact ⟨this.1, this.2.trans (by rw [startLatin_raw])⟩
    · exact inputCore_good_raw c ch hd' hg

theorem setDirect_good_raw (c : Composer) (b : Bool) (hg : Good c) :
    Good (c.setDirect b) ∧ (c.setDirect b).raw = c.raw := by
  unfold setDirect
  split
  · exact ⟨hg, rfl⟩
  · split
    · exact ⟨fun _ => flush_pending c, by rw [← flush_raw c]; rfl⟩
    · exact ⟨fun h => by simp at h, rfl⟩

/-- 打った文字 (Backspace と取り消しを含まない操作列で)。 -/
def typed : List Op → List Char
  | [] => []
  | .key ch :: os => ch :: typed os
  | _ :: os => typed os

def NoErase (ops : List Op) : Prop := ∀ o ∈ ops, o ≠ .backspace ∧ o ≠ .clear

theorem foldl_raw (ops : List Op) (c : Composer) (hg : Good c) (h : NoErase ops) :
    (ops.foldl step c).raw = c.raw ++ typed ops := by
  induction ops generalizing c with
  | nil => simp [typed]
  | cons o os ih =>
    have hos : NoErase os := fun o' ho' => h o' (List.mem_cons_of_mem _ ho')
    have ho := h o List.mem_cons_self
    simp only [List.foldl_cons]
    cases o with
    | key ch =>
      have := input_good_raw c ch hg
      rw [step, ih _ this.1 hos, this.2]; simp [typed]
    | backspace => exact absurd rfl ho.1
    | clear => exact absurd rfl ho.2
    | flush =>
      rw [step, ih _ (fun _ => flush_pending c) hos, flush_raw]; simp [typed]
    | direct b =>
      have := setDirect_good_raw c b hg
      rw [step, ih _ this.1 hos, this.2]; simp [typed]

/-- Backspace と取り消しを使わない限り、`raw` は打った文字の並びそのもの。 -/
theorem raw_eq_typed (ops : List Op) (h : NoErase ops) : (run ops).raw = typed ops := by
  simpa [run, Composer.raw] using foldl_raw ops {} (fun _ => rfl) h

/-! ## 4. 英字をそのまま足している間は、打ちかけが残らない -/

theorem backspace_good (c : Composer) (hg : Good c) : Good c.backspace := by
  -- dropOne: 英字・直接入力の状態なら打ちかけは空なので、かなを消すだけ
  have h1 : Good c.dropOne := by
    intro hf
    unfold dropOne at hf ⊢
    by_cases hp : c.pending = []
    · simp only [hp, ne_eq, not_true_eq_false, ite_false] at hf ⊢
      split <;> simp_all
    · simp only [hp, ne_eq, not_false_eq_true, ite_true] at hf
      exact absurd (hg hf) hp
  have h2 : Good c.dropOne.endLatin := by
    intro hf; unfold endLatin at hf ⊢
    split
    · next hc => exact h1 (by simp_all)
    · next hc => exact h1 (by simpa [hc] using hf)
  intro hf
  unfold backspace reclaim at hf ⊢
  split
  · next hc => simp_all
  · next hc => exact h2 (by simpa [hc] using hf)

theorem step_good (c : Composer) (o : Op) (hg : Good c) : Good (c.step o) := by
  cases o with
  | key ch => exact (input_good_raw c ch hg).1
  | backspace => exact backspace_good c hg
  | flush => exact fun _ => flush_pending c
  | direct b => exact (setDirect_good_raw c b hg).1
  | clear => intro _; rfl

/-- どんな操作列のあとでも、英字をそのまま足している間 (英字入力・直接入力) は打ちかけが残っていない。
だから、あとから打った英字が打ちかけより前に入ることはない。 -/
theorem good_always (ops : List Op) : Good (run ops) := by
  suffices ∀ c, Good c → Good (ops.foldl step c) from this {} (fun _ => rfl)
  induction ops with
  | nil => exact fun c h => h
  | cons o os ih => exact fun c h => ih _ (step_good c o h)

/-! ## 5. 直した振る舞いの例 -/

/-- 「kya」と打って 1 字消すと、かなは「き」、raw も「ki」になる (英数キーで ki になる)。 -/
theorem raw_after_backspace :
    let c := run [.key 'k', .key 'y', .key 'a', .backspace]
    c.kana = ['き'] ∧ c.raw = ['k', 'i'] := by
  native_decide

/-- 「dsA」と打って 2 字消すと英字入力が終わり、残った「d」は打ちかけに戻る。続けて「a」で「だ」。 -/
theorem latin_ends_after_backspace :
    let c := run [.key 'd', .key 's', .key 'A', .backspace, .backspace, .key 'a']
    c.kana = ['だ'] ∧ c.pending = [] ∧ c.raw = ['d', 'a'] := by
  native_decide

/-- 英数で直接入力にしてから消しても、前の英字は打ちかけに戻らない (直接入力の文字が前に入らない)。 -/
theorem direct_keeps_order_after_backspace :
    let c := run [.key 'd', .key 's', .direct true, .key 'x', .backspace, .backspace, .key 'a']
    c.kana = ['d', 'a'] ∧ c.pending = [] := by
  native_decide

end Tsumugi
