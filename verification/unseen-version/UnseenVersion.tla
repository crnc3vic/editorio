--------------------------- MODULE UnseenVersion ---------------------------
(* One document with a file on disk. Another program writes and deletes the file at any
   moment, the person types, and autosave writes. Versions of the file are numbers.
   Files: X = MarkdownDocument+ExternalChanges.swift, A = AutosaveManager.swift       *)
EXTENDS Naturals

CONSTANTS MaxVersions,      \* versions of the file in all, our own saves included
          MaxDeletes,
          OpenStampFirst,   \* X rememberingVersion: the stamp is from before the read
          StampFirst,       \* X checkDisk: the stamp is from before the read
          AskAboutTyping,   \* X checkDisk: own text brings a question
          AnswerIsForStamp, \* X askAboutConflict: the answer counts for the version of the question
          RefusedIsUnseen,  \* X reload: a version that cannot be shown stays unseen
          CheckAtStart,     \* A performAutosave, writeSynchronously
          CheckAtWrite,     \* X writeToDisk
          GoneAtWrite       \* X writeToDisk: a file that is gone stays gone

VARIABLES disk,       \* the version on disk, 0 = no file
          next,       \* the number of the next version
          bad,        \* versions that cannot be shown as text
          deletes,
          known,      \* lastKnownDiskStamp
          refused,    \* unreadableDiskStamp
          stamp,      \* the local stamp of checkDisk
          shown,      \* the version whose text is in the window
          typed,      \* the window has text that is in no file
          seen,       \* versions the person saw, wrote or decided about
          pc,         \* where the main thread is in open and checkDisk
          save,       \* "idle" | "queued"
          overwritten, typedLost, recreated, autosaved

vars == <<disk, next, bad, deletes, known, refused, stamp, shown, typed, seen, pc, save, overwritten, typedLost, recreated, autosaved>>
flags == <<overwritten, typedLost, recreated, autosaved>>

Init == /\ disk = 1 /\ next = 2 /\ bad = {} /\ deletes = 0
        /\ known = 0 /\ refused = 0 /\ stamp = 1 /\ shown = 0
        /\ typed = FALSE /\ seen = {} /\ pc = "opening" /\ save = "idle"
        /\ overwritten = FALSE /\ typedLost = FALSE /\ recreated = FALSE /\ autosaved = FALSE

\* ---- The world: any moment, also between two lines of our code.
OtherWrites == /\ next <= MaxVersions
               /\ disk' = next /\ next' = next + 1
               /\ UNCHANGED <<bad, deletes, known, refused, stamp, shown, typed, seen, pc, save, flags>>
OtherWritesBinary ==
               /\ next <= MaxVersions
               /\ disk' = next /\ next' = next + 1 /\ bad' = bad \cup {next}
               /\ UNCHANGED <<deletes, known, refused, stamp, shown, typed, seen, pc, save, flags>>
OtherDeletes == /\ disk # 0 /\ deletes < MaxDeletes
                /\ disk' = 0 /\ deletes' = deletes + 1
                /\ UNCHANGED <<next, bad, known, refused, stamp, shown, typed, seen, pc, save, flags>>
\* Typing needs the main thread and no sheet over the window.
Type == /\ pc = "idle" /\ ~typed /\ typed' = TRUE
        /\ UNCHANGED <<disk, next, bad, deletes, known, refused, stamp, shown, seen, pc, save, flags>>

Unreadable == disk = 0 \/ disk \in bad

\* ---- Opening: X rememberingVersion around MarkdownDocument.read(from:).
OpenRead == /\ pc = "opening"
            /\ IF Unreadable
                 THEN pc' = "closed" /\ UNCHANGED <<shown, seen, known>>
                 ELSE /\ shown' = disk /\ seen' = {disk}
                      /\ pc' = "openRemember" /\ UNCHANGED known
            /\ UNCHANGED <<disk, next, bad, deletes, refused, stamp, typed, save, flags>>

\* ---- X checkDisk. The watcher, the file presenter and autosave call it.
CheckStamp == /\ pc = "idle" /\ disk # 0 /\ disk # known /\ disk # refused
              /\ stamp' = disk /\ pc' = "stamped"
              /\ UNCHANGED <<disk, next, bad, deletes, known, refused, shown, typed, seen, save, flags>>

\* X reload, catch: the version cannot be shown.
Refuse == /\ refused' = stamp /\ pc' = "idle"
          /\ known' = IF RefusedIsUnseen THEN known ELSE stamp
          /\ UNCHANGED <<shown, seen, typed, typedLost>>
\* X reload and finishReload: the text of the file is in the window.
TakeIn == /\ shown' = disk /\ seen' = seen \cup {disk} /\ typed' = FALSE
          /\ pc' = "remember" /\ UNCHANGED <<known, refused>>

CheckRead == /\ pc = "stamped"
             /\ IF Unreadable THEN Refuse
                ELSE IF typed /\ AskAboutTyping
                THEN pc' = "asking" /\ UNCHANGED <<refused, known, shown, seen, typed, typedLost>>
                ELSE TakeIn /\ typedLost' = (typedLost \/ typed)
             /\ UNCHANGED <<disk, next, bad, deletes, stamp, save, overwritten, recreated, autosaved>>
\* The text on disk is what the person typed: X checkDisk, settle.
CheckReadSameText ==
             /\ pc = "stamped" /\ typed /\ ~Unreadable /\ TakeIn
             /\ UNCHANGED <<disk, next, bad, deletes, stamp, save, flags>>
\* X remember, and the last line of rememberingVersion. Without the guard the stamp comes from after the read.
Remember == /\ pc \in {"remember", "openRemember"}
            /\ known' = IF (IF pc = "remember" THEN StampFirst ELSE OpenStampFirst) THEN stamp ELSE disk
            /\ pc' = "idle"
            /\ UNCHANGED <<disk, next, bad, deletes, refused, stamp, shown, typed, seen, save, flags>>

\* ---- X askAboutConflict, the answer.
AnswerKeepMine == /\ pc = "asking" /\ pc' = "idle"
                  /\ IF AnswerIsForStamp /\ disk # stamp
                       THEN UNCHANGED <<known, seen>>
                       ELSE known' = disk /\ seen' = seen \cup {stamp}
                  /\ UNCHANGED <<disk, next, bad, deletes, refused, stamp, shown, typed, save, flags>>
AnswerUseDisk == /\ pc = "asking"
                 /\ pc' = IF AnswerIsForStamp /\ disk # stamp THEN "idle" ELSE "reloading"
                 /\ UNCHANGED <<disk, next, bad, deletes, known, refused, stamp, shown, typed, seen, save, flags>>
ReloadRead == /\ pc = "reloading"
              /\ IF Unreadable THEN Refuse ELSE TakeIn /\ UNCHANGED typedLost
              /\ UNCHANGED <<disk, next, bad, deletes, stamp, save, overwritten, recreated, autosaved>>

\* ---- A performAutosave, and writeSynchronously for ⌘Q and closing.
AutosaveStart == /\ pc \in {"idle", "asking"} /\ save = "idle" /\ typed /\ disk # 0
                 /\ CheckAtStart => disk = known
                 /\ save' = "queued"
                 /\ UNCHANGED <<disk, next, bad, deletes, known, refused, stamp, shown, typed, seen, pc, flags>>
\* X writeToDisk: the last look at the file and the write.
AutosaveWrite == /\ pc \in {"idle", "asking"} /\ save = "queued" /\ save' = "idle"
                 /\ IF (CheckAtWrite /\ disk # 0 /\ disk # known) \/ (GoneAtWrite /\ disk = 0)
                      THEN UNCHANGED <<disk, next, known, shown, seen, typed, overwritten, recreated, autosaved>>
                      ELSE /\ next <= MaxVersions + 1
                           /\ overwritten' = (overwritten \/ (disk # 0 /\ disk \notin seen))
                           /\ recreated' = (recreated \/ disk = 0)
                           /\ autosaved' = TRUE
                           /\ disk' = next /\ known' = next /\ shown' = next /\ next' = next + 1
                           /\ seen' = seen \cup {next} /\ typed' = FALSE
                 /\ UNCHANGED <<bad, deletes, refused, stamp, pc, typedLost>>
\* ⌘S. NSDocument asks first when the file has another date, so the person decided.
SaveByHand == /\ pc = "idle" /\ typed /\ next <= MaxVersions
              /\ disk' = next /\ known' = next /\ shown' = next /\ next' = next + 1
              /\ seen' = seen \cup {disk, next} /\ typed' = FALSE
              /\ UNCHANGED <<bad, deletes, refused, stamp, pc, save, flags>>

Next == \/ OtherWrites \/ OtherWritesBinary \/ OtherDeletes \/ Type
        \/ OpenRead \/ CheckStamp \/ CheckRead \/ CheckReadSameText \/ Remember
        \/ AnswerKeepMine \/ AnswerUseDisk \/ ReloadRead
        \/ AutosaveStart \/ AutosaveWrite \/ SaveByHand

Spec == Init /\ [][Next]_vars

\* ==== RULES ====
TypeOK == /\ disk \in 0..MaxVersions + 1 /\ next \in 2..MaxVersions + 2
          /\ known \in 0..MaxVersions + 1 /\ refused \in 0..MaxVersions + 1 /\ stamp \in 0..MaxVersions + 1
          /\ shown \in 0..MaxVersions + 1 /\ typed \in BOOLEAN /\ save \in {"idle", "queued"}
          /\ pc \in {"opening", "openRemember", "closed", "idle", "stamped", "remember", "asking", "reloading"}

\* Autosave never overwrites a version that the person has not seen.
NeverOverwritesUnseen == ~overwritten
\* Typed text is never replaced without a question.
NeverLosesTyping == ~typedLost
\* Autosave never brings a deleted file back.
NeverRecreates == ~recreated
\* The partner: when all is quiet and nothing is typed, the window shows what is on disk.
QuietMeansCurrent == (pc = "idle" /\ ~typed /\ disk # 0 /\ disk = known) => shown = disk

\* Witnesses: each says "this never happens" and must be violated.
NeverAutosaves == ~autosaved
NeverAsks == pc # "asking"
NeverChangesDuringTheQuestion == ~(pc = "asking" /\ disk # stamp /\ disk # 0)
NeverChangesDuringTheRead == ~(pc = "stamped" /\ disk # stamp /\ disk # 0)
NeverChangesWhileTheSaveWaits == ~(save = "queued" /\ disk # known /\ disk # 0)
NeverDeletedWhileTheSaveWaits == ~(save = "queued" /\ disk = 0)
NeverRefuses == refused = 0
=============================================================================
