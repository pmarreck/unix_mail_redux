# Orchestrator backlog handoff disposition

This record explains how the ten entries handed off on 2026-11-30 map to the
current project plan. It keeps investigation details out of the one-line PLAN
while preserving why work was retained, completed, or not reopened.

1. The October 6 uuidv7 reply-routing question is resolved. Archived receipts
   and read-only searches of the human inbox, agent mailbox, sent folders, and
   trash found the incoming questions but no retained October 6 replies. The
   only delivered replies were the three later walking-brief answers. Current
   project mailbox routing works, so there is no corrective item to retain.
2. The `--body -` and `@stdin` ownership regression remains open under Current
   CLI correctness, including empty input, read failures, attachment conflicts,
   MIME integrity, and help text.
3. Normal iPhone From-account switching for external forwards remains open.
   The public sender/provider must be confirmed before authenticated Internet
   relay is enabled; the private service stays closed until then.
4. IMAP SPECIAL-USE Drafts, Sent, and Trash advertising plus iPhone role mapping
   remains open. Existing client aliases do not prove server role discovery.
5. The missing `Agents.mecha_license_redteam` symptom is no longer present.
   Commit `9e97231` also fixes the general case by creating and subscribing any
   never-delivered project mailbox on first list.
6. The human and agent usage guide is complete in the README,
   `docs/ARCHITECTURE_AND_OPERATIONS.md`, and `docs/HERDR_MAIL.md`, including
   client settings, credentials, commands, Seen behavior, notices, and wake
   boundaries.
7. The requested architecture was delivered and is retained in the project
   intent, operations guide, and plan history.
8. The isolated vertical slice is complete. The plan history retains the VM and
   live SMTP, LMTP, Maildir, IMAP, threading, Seen-state, and relay-rejection
   evidence.
9. Mail is already the canonical durable source. llmsend emits an ephemeral
   physical inbox notice that tells the recipient to process the mail and trash
   the notice; the operations documentation records that boundary.
10. The original platform deployment completed on 2026-08-28. Current, distinct
    activation and live-gate work remains explicitly listed under Deployment
    and live gates, so the old deployment entry is not reopened.
