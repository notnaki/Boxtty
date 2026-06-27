# Plan: finish Gmail backend parity with Caelis (boxtty-mac)

Goal: bring the native SwiftUI client to functional parity with the Caelis Rust
mail backend (`Caelis/src-tauri/src/mail`), then it's ready for the "rest"
(Vesta-style scriptability, Superhuman polish).

Already shipped (commits 1549c76, 0a7ed7d): reply threading, real recipients,
CC/BCC, RFC-2047 subjects, 401 retry, bulk server sync, undo re-sync, Gmail
batch fetch (N+1→1), stale-body invalidation, snooze expiry.

## Global constraints
- Keep the `MailSource` protocol as the seam; `MockMailSource` stays a no-op impl.
- Optimistic local update + async remote, matching existing `AppState` patterns.
- Every non-trivial logic path adds an assert to `SelfCheck.swift` (no test frameworks).
- Build must stay green: `xcodebuild -scheme Boxtty` + `--selfcheck` exits 0.
- Don't break `threads.json` decode (new persisted fields must be optional/defaulted).

## Tasks (independent unless noted)

### T1 — Server-truth folders (Trash/Archive/Spam) [HIGH: correctness]
Today `loadThreads` only queries INBOX/SENT/DRAFT, so archive/trash are
local-only and revert on reload; the Trash folder is fiction.
- Add label queries for TRASH and SPAM; derive `archived`/`trashed` from the
  server labels via Caelis priority (TRASH>SPAM>DRAFT>SENT>INBOX>archive) in
  `threadSummary`, instead of the local-flag heuristic.
- A thread with no INBOX/SENT/DRAFT/TRASH/SPAM label ⇒ `archived = true`.
- Reconcile reload so a server-side archive/trash sticks and a local optimistic
  one is confirmed (don't clobber an in-flight optimistic change — keep the
  existing snapshot/merge approach, just seed flags from labels).
- SelfCheck: `folderFromLabels` priority table.

### T2 — historyId incremental sync [HIGH: "fast like Caelis"]
Full re-fetch every 60s is wasteful.
- Capture `historyId` from `users/me/profile` after a full load.
- Poll uses `users/me/history?startHistoryId=…` → changed/added/deleted ids;
  fetch only those (batch), apply label deltas locally. Fall back to a full
  `loadThreads` on `404 historyId too old`.
- SelfCheck: history-delta collapsing (added/deleted/label-changed) on a
  synthetic payload.

### T3 — Attachments (receive) [MED: feature parity]
- Parse attachment leaves (filename, mime, size, attachmentId, partIndex) in the
  payload walk; add to `Message`.
- Show an attachment chip row in `ThreadDetailView`; click → download via
  `messages/{id}/attachments/{attId}` (base64url) → save to ~/Downloads.
- SelfCheck: attachment extraction + `humanSize`.

### T4 — HTML compose + Gmail drafts [MED: feature parity]
- `Outgoing.htmlBody`; `buildRFC822` emits multipart/alternative when present
  (port `compose.rs::push_body`); multipart/mixed wrap when attachments exist.
- `saveDraft` → `POST users/me/drafts`; compose "save draft" + drafts folder
  shows real Gmail drafts.
- SelfCheck: multipart/alternative framing + boundary closure.

### T5 — Inline images (cid:) [LOW]
- Resolve `src="cid:…"` in HTML bodies to `data:` URIs from inline parts so the
  WebView renders embedded images.

## Sequencing
T1 → T2 (T2 builds on label-aware summaries). T3, T4, T5 independent.
