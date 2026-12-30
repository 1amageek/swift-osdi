import Std

def finiteBits (x : BitVec 64) : Bool :=
  (x &&& 0x7ff0000000000000) != 0x7ff0000000000000

theorem unsignedMagnitude (x : BitVec 64) :
    decide ((x <<< 1) < 0xffe0000000000000) = finiteBits x := by
  unfold finiteBits
  bv_decide

theorem everyChannel (groups : List (List (BitVec 64))) :
    groups.all (fun block => block.all finiteBits) = groups.flatten.all finiteBits := by
  induction groups with
  | nil => rfl
  | cons head tail ih =>
    rw [List.flatten_cons, List.all_append, List.all_cons, ih]

theorem preservedBytes (chunks : List (List UInt8)) :
    chunks.flatten.length = (chunks.map List.length).sum := by
  simp [List.length_flatten]
