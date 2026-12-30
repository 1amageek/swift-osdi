-- The reference enumerates a model value before each applicable override.
-- Identifier and value types are arbitrary. Equality preserves order and multiplicity.
def scopes {α : Type} (p : α × Bool) : List (α × Bool) :=
  (p.1, false) :: (if p.2 then [(p.1, true)] else [])

theorem orderedSnapshot {α : Type} (chunks : List (List (α × Bool))) :
    (chunks.map (fun chunk => chunk.flatMap scopes)).flatten =
      chunks.flatten.flatMap scopes := by
  induction chunks with
  | nil => rfl
  | cons head tail ih => simp [List.flatMap_append, ih]

theorem resolvedCount {α : Type} (entries : List (α × Bool)) :
    (entries.flatMap scopes).length =
      entries.length + (entries.filter (fun p => p.2)).length := by
  induction entries with
  | nil => rfl
  | cons head tail ih =>
    cases head with
    | mk id inst =>
      cases inst <;> simp [scopes, ih] <;> omega
