# Private folder media (app 1.1 and later)

Open **Outputs** on the dashboard, or an attachment in a worker’s milestones. Reviewed images have thumbnails, MP4s play in the app, and PDFs have a scrollable preview. New manifest entries appear on the next foreground refresh. iCloud can take longer to deliver large files; use **Retry** if a file is still syncing. When the app is open, it prepares up to two recent files (up to 8 MB per file) for offline viewing. Other files load on tap. Files opened successfully are cached on that device. The most recent 200 MB of folder media are retained; older files can load again from the private folder. The small local availability record stores only the last check time and file counts, not names or identifiers. Clearing on-device data also removes cached previews.

The publisher must explicitly select each artifact it has already reviewed for that folder’s audience. The app does not import your chat history, watch other apps, or discover private work. Do not place raw screenshots, prompts, tokens, or sensitive personal data in a shared folder. Check the folder's sharing settings **before** staging anything. No public upload or web URL is required.

1. Stage one reviewed file in the private folder you already follow:
   ```sh
   python3 Tools/stage_media.py --reviewed --folder "/path/to/your/private/folder" "/path/to/reviewed-output.png"
   ```
2. Use the returned `kind` and `relativePath` on a published milestone artifact, along with a unique, stable presentation `id` and a human-readable `title`. Publish the updated snapshot **after** the file is available. Keep earlier entries. Use a new artifact ID for a revised file.
3. The same v1 JSON works with older readers, which ignore the optional field. Older readers may ask for a manual import. The new app resolves this field **only** from an explicitly followed folder; importing a standalone JSON or an HTTPS feed does not grant file access.

Files live at `media/<lowercase SHA-256 of bytes>.<png|jpg|mp4|pdf>`. The reader checks the digest, type and 50 MB limit before preview and rejects links and arbitrary paths. A folder reference cannot be combined with an HTTPS URL. The generic staging tool is local-only: it does not publish a snapshot or infer approval. Paths, original filenames and local signing data do not belong in a public source checkout.


## Lifecycle updates and freshness

The phone is a read-only viewer. It does **not** have a public API into a Dot's worker runtime. A trusted producer must publish user-facing lifecycle events. On start, rotation, milestone, finish or block:

- Re-read the latest private snapshot. Keep stable swarm/worker/milestone IDs and previous events. Add a reviewed milestone (one stable event ID for retry); update the affected worker's status, assignment and timestamp. Never mark queued or paused work as running.
- Optionally set a positive integer `presentationSlot` (a publisher-defined lane, not an internal runtime identifier). Reuse that lane when a replacement takes over; preserve different worker identities and histories. A worker without a published slot gets a stable, source-local **worker number**, not a fabricated runtime slot. Optional `archivedAt` moves a worker to the Archive filter without inventing a new legacy status value.
- In an authorized private producer, append only the reviewed files you intend for the audience, wait for their private upload, advance `generatedAt`, and atomically replace `swarm-snapshot.json`. Compare the previous generation before replacing and re-merge if another publisher won the race.
- When the app is in the foreground, provider change notifications trigger a refresh; a timer checks every 10 seconds as a fallback for followed folders. File providers may delay delivery. The app displays both last publication and last successful check. This does not imply continuous background execution or a raw/live worker-screen feed. The optional HTTPS mode continues to use its separate 30-second foreground poll.

## Run the regression tests

```sh
swift test
python3 Tools/make_ios_qa.py /tmp/swarm-tracker-qa
xcodebuild -project /tmp/swarm-tracker-qa/SwarmTracker.xcodeproj -scheme SwarmTracker \
  -destination 'platform=iOS Simulator,name=iPhone Air' -parallel-testing-enabled NO test
```

Use a fresh temporary directory and an installed simulator. The QA project uses only bundled synthetic media, never the private followed folder or personal signing configuration.
