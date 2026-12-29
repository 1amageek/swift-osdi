------------------------------ MODULE Phi ------------------------------
EXTENDS Naturals, Sequences, FiniteSets, TLC
VARIABLES phase, wire, reserved, values, staged
vars == <<phase, wire, reserved, values, staged>>
R == {1, 2}
Edges == [dst : R, pred : R, src : R]
Tapes == UNION {[1..n -> Edges] : n \in 0..3}
Indices == DOMAIN wire
Selected == {i \in Indices : wire[i].pred = 1}
Destinations == {wire[i].dst : i \in Indices}
First == {i \in Indices : \A j \in 1..(i-1) : wire[i].dst # wire[j].dst}
Pairs == {<<wire[i].dst, wire[i].pred>> : i \in Indices}
Unique == Cardinality(Pairs) = Len(wire)
Complete == \A d \in Destinations : \E i \in Selected : wire[i].dst = d
Accept == Cardinality(First) = Cardinality(Selected)
Initial == [d \in R |-> d]
Init == /\ wire \in Tapes /\ phase = "reserve" /\ reserved = FALSE
        /\ values = Initial /\ staged = <<>>
Next ==
    \/ /\ phase = "reserve" /\ phase' = "validate" /\ reserved' \in BOOLEAN
       /\ UNCHANGED <<wire, values, staged>>
    \/ /\ phase = "validate" /\ reserved' = FALSE
       /\ phase' = IF Unique THEN "stage" ELSE "rejected"
       /\ UNCHANGED <<wire, values, staged>>
    \/ /\ phase = "stage" /\ phase' = "check"
       /\ staged' = [i \in Selected |-> values[wire[i].src]]
       /\ UNCHANGED <<wire, reserved, values>>
    \/ /\ phase = "check" /\ phase' = IF Accept THEN "write" ELSE "rejected"
       /\ UNCHANGED <<wire, reserved, values, staged>>
    \/ /\ phase = "write" /\ phase' = "done"
       /\ values' = [d \in R |-> IF d \in Destinations
               THEN staged[CHOOSE i \in Selected : wire[i].dst = d] ELSE values[d]]
       /\ UNCHANGED <<wire, reserved, staged>>
    \/ /\ phase \in {"done", "rejected"} /\ UNCHANGED vars
Invariant ==
    /\ reserved => phase = "validate"
    /\ Cardinality(First) = Cardinality(Destinations)
    /\ Unique => (Accept <=> Complete)
    /\ phase \in {"write", "done"} => Unique /\ Complete
    /\ phase = "rejected" => ~(Unique /\ Complete)
    /\ phase # "done" => values = Initial
    /\ phase = "done" => \A i \in Selected : values[wire[i].dst] = Initial[wire[i].src]
============================================================================
