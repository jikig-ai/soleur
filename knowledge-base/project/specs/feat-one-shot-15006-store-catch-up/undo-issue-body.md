When a user takes back a commit that was already saved (`git reset`) and adds nothing new, the saved copy keeps it. A fresh copy, after a deploy or on the other web host, shows the commit again. No committed work is lost.

Moving the saved copy back is not enough: the other host still holds the commit and saves it again. A working design keeps the undone commit on a rescue branch and records when the undo happened. The other host's save and session start read that record. The ruling and a throwaway version (server +76/-7 in 3 files, tests +94 in 2 files) are in the spec folder of PR #15091, `cto-ruling.md` Q1 and `undo-prototype-*.patch`.

Known limits: a commit already on GitHub still comes back from there, and so does one that new work was built on. The size excludes the ADR and register text.

Build it when a user reports undone work that came back, or when `undo_kept` events come from more than one user in 30 days.

Ref #15006

User-Impact: the chat page (/dashboard/chat) and the knowledge base page (/dashboard/kb) can show work again that the user had undone
Fix-Size: 177 lines / 5 files
