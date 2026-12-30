------------------------- MODULE StagedAdmission ---------------------------
EXTENDS Naturals
VARIABLES phase, terminal, opened, closed, bytes, digest, stable, cancelled
vars == <<phase, terminal, opened, closed, bytes, digest, stable, cancelled>>
Init == /\ phase = "source" /\ terminal = FALSE /\ opened = FALSE
        /\ closed = FALSE /\ bytes = 0 /\ digest = FALSE /\ stable = FALSE /\ cancelled = FALSE
Source == /\ phase = "source" /\ terminal' \in BOOLEAN
          /\ phase' = IF terminal' THEN "verify" ELSE "fail"
          /\ UNCHANGED <<opened, closed, bytes, digest, stable, cancelled>>
Open == /\ phase = "verify" /\ opened' \in BOOLEAN
        /\ phase' = IF opened' THEN "read" ELSE "fail"
        /\ UNCHANGED <<terminal, closed, bytes, digest, stable, cancelled>>
Read == /\ phase = "read" /\ bytes' \in bytes..3
        /\ phase' = IF bytes' = bytes THEN "close" ELSE
                        IF bytes' = 3 THEN "check" ELSE "read"
        /\ UNCHANGED <<terminal, opened, closed, digest, stable, cancelled>>
Check == /\ phase = "check" /\ digest' \in BOOLEAN /\ stable' \in BOOLEAN
         /\ phase' = "close" /\ UNCHANGED <<terminal, opened, closed, bytes, cancelled>>
Cancel == /\ phase \in {"verify", "read", "check"} /\ cancelled' = TRUE
          /\ phase' = IF opened THEN "close" ELSE "fail"
          /\ UNCHANGED <<terminal, opened, closed, bytes, digest, stable>>
Close == /\ phase = "close" /\ ~closed /\ closed' = TRUE
         /\ \E ok \in BOOLEAN : phase' = IF ok /\ digest /\ stable /\ ~cancelled
                  THEN "native" ELSE "fail"
         /\ UNCHANGED <<terminal, opened, bytes, digest, stable, cancelled>>
Next == Source \/ Open \/ Read \/ Check \/ Cancel \/ Close
        \/ (phase \in {"native","fail"} /\ UNCHANGED vars)
Safe == phase = "native" => (terminal /\ opened /\ closed /\ bytes = 3 /\ digest /\ stable /\ ~cancelled)
Released == phase \in {"native","fail"} => (opened = closed)
=============================================================================
