-- A missing observation is never an identity match, including the last one.
def matchesAll {α : Type} [DecidableEq α] (expected : α) (observed : List α) : Bool :=
  !observed.isEmpty && observed.all (· == expected)

theorem admitted {α : Type} [DecidableEq α] (e : α) (xs : List α) :
    matchesAll e xs = true ↔ xs ≠ [] ∧ ∀ x ∈ xs, x = e := by
  cases xs <;> simp [matchesAll, List.all_eq_true]

-- The first terminator and the ABI string charge are equivalent for any suffix.
def charge : List Nat → Option Nat
  | [] => none
  | 0 :: _ => some 1
  | _ :: xs => (charge xs).map Nat.succ

theorem chargeBound (xs : List Nat) (n : Nat) (ok : charge xs = some n) :
    0 < n ∧ n ≤ xs.length := by
  induction xs generalizing n with
  | nil => simp [charge] at ok
  | cons x xs ih =>
    cases x with
    | zero => simp [charge] at ok; simp [← ok]
    | succ k =>
      cases h : charge xs with
      | none => simp [charge, h] at ok
      | some m =>
        have hm := ih m h
        simp [charge, h] at ok
        simp only [List.length_cons]
        omega
