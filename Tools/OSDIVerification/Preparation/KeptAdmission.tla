-------------------------- MODULE KeptAdmission ---------------------------
EXTENDS Naturals
CONSTANT Clients
VARIABLES image, winner, source, checked, stage, done, admitted
vars == <<image, winner, source, checked, stage, done, admitted>>
Init == /\ image \in {0, 3}
        /\ winner = 0
        /\ source = [i \in Clients |-> "pending"]
        /\ checked = [i \in Clients |-> 0]
        /\ stage = [i \in Clients |-> FALSE]
        /\ done = {}
        /\ admitted = {}
Source(i) ==
    /\ source[i] = "pending"
    /\ \E r \in {"closed","failed"} : source' = [source EXCEPT ![i] = r]
    /\ UNCHANGED <<image, winner, checked, stage, done, admitted>>
Stage(i) ==
    /\ source[i] = "closed" /\ ~stage[i] /\ image = 0
    /\ stage' = [stage EXCEPT ![i] = TRUE]
    /\ UNCHANGED <<image, winner, source, checked, done, admitted>>
Publish(i) ==
    /\ stage[i] /\ image = 0 /\ image' = i /\ winner' = i
    /\ checked' = [checked EXCEPT ![i] = i]
    /\ UNCHANGED <<source, stage, done, admitted>>
Verify(i) ==
    /\ image \in (Clients \cup {3}) /\ checked[i] = 0
    /\ checked' = [checked EXCEPT ![i] = image]
    /\ UNCHANGED <<image, winner, source, stage, done, admitted>>
Join(i) ==
    /\ source[i] = "closed" /\ checked[i] # 0
    /\ checked[i] = image /\ image # 4
    /\ done' = done \cup {i} /\ admitted' = admitted \cup {<<i, image>>}
    /\ UNCHANGED <<image, winner, source, checked, stage>>
FailOrCancel(i) ==
    /\ done' = done \cup {i}
    /\ UNCHANGED <<image, winner, source, checked, stage, admitted>>
Replace ==
    /\ image \in (Clients \cup {3}) /\ image' = 4
    /\ UNCHANGED <<winner, source, checked, stage, done, admitted>>
Next == Replace \/ (\E i \in Clients \ done :
            Source(i) \/ Stage(i) \/ Publish(i) \/ Verify(i) \/ Join(i) \/ FailOrCancel(i))
        \/ (done = Clients /\ UNCHANGED vars)
Unique == winner # 0 => stage[winner] /\ image \in {winner,4}
Safe == \A event \in admitted :
          LET i == event[1] IN
          /\ source[i] = "closed" /\ i \in done
          /\ checked[i] = event[2] /\ event[2] = (IF winner = 0 THEN 3 ELSE winner)
=============================================================================
