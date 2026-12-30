--------------------------- MODULE Evaluation ----------------------------
EXTENDS Naturals
VARIABLES phase, flags, fresh, mode, density, laws, history
vars == <<phase, flags, fresh, mode, density, laws, history>>

Init == /\ phase = "idle" /\ flags = 0 /\ fresh = 0
        /\ mode = "dc" /\ density = TRUE /\ laws = TRUE /\ history = 0
Start == /\ phase = "idle" /\ phase' = "input"
         /\ flags' = 0 /\ fresh' = 0 /\ mode' \in {"dc", "noise"}
         /\ UNCHANGED <<density, laws, history>>
Reject == /\ phase = "input" /\ phase' = "error"
          /\ UNCHANGED <<flags, fresh, mode, density, laws, history>>
Run == /\ phase = "input" /\ phase' = "check"
       /\ fresh' \in {0, 1, 2, 4, 8, 12} /\ flags' = fresh'
       /\ density' \in BOOLEAN /\ laws' \in BOOLEAN /\ UNCHANGED <<mode, history>>
Check == /\ phase = "check"
         /\ phase' = IF flags # 2 /\ (mode # "noise" \/ (density /\ laws))
                      THEN "view" ELSE "error"
         /\ UNCHANGED <<flags, fresh, mode, density, laws, history>>
End == /\ phase \in {"error", "view"} /\ phase' = "idle"
       /\ UNCHANGED <<flags, fresh, mode, density, laws, history>>
Next == Start \/ Reject \/ Run \/ Check \/ End
CallScope == /\ flags = fresh /\ (phase = "input" => flags = 0) /\ history = 0
SafeView == phase = "view" => (fresh # 2 /\ (mode = "noise" => (density /\ laws)))
=============================================================================
