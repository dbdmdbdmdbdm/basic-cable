# TestFlight public link

A public link lets anyone install Basic Cable from a URL — up to 10,000
testers, on Apple TV as well as iPhone/iPad (tvOS has a native TestFlight
app). No UDIDs, no per-tester invites.

## One-time setup

1. **Accept the outstanding Apple agreement.** Until this is done, every
   App Store Connect API call — including the developer-portal endpoints
   (`/v1/certificates`, `/v1/bundleIds`) — returns
   `403 FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED`. The breadth of
   the block points at the Apple Developer Program License Agreement
   rather than just the Free/Paid Apps agreement, so check both:
   - developer.apple.com → Account → Agreements
   - appstoreconnect.com → Business

2. **Upload a build.** TestFlight builds expire 90 days after upload, so
   there must be a live one:

   ```bash
   git commit -am "Build 40" && git tag v1.0-build40
   git push origin main v1.0-build40
   ```

   The tag push triggers `.github/workflows/release.yml`, which archives
   and uploads both platforms (~3 min). **A green run does not mean
   uploaded** — `altool` exits 0 even on rejection, though the workflow
   now greps for `UPLOAD FAILED`. Always confirm the build appears in ASC.

3. **Run the setup script.** Idempotent — safe to re-run:

   ```bash
   python3 docs/appstore/testflight-setup.py           # set up, don't submit
   python3 docs/appstore/testflight-setup.py --submit  # also send to Beta App Review
   ```

   It writes the beta app description and feedback email, sets the review
   contact and demo-mode notes, creates the `Public Beta` group with the
   public link enabled, attaches the newest unexpired build per platform,
   and sets the per-build "What to Test" notes.

4. **Beta App Review.** External testing needs Apple's sign-off — lighter
   than full App Store review, usually about a day. The reviewer has no
   Tunarr server, so demo mode is what carries it; the review notes point
   them straight at TRY THE DEMO.

5. **Share the link.** `https://testflight.apple.com/join/XXXXXXXX`, printed
   by the script once Apple mints it.

## The recurring cost

**Builds expire 90 days after upload.** When the current one expires the
link stops working for new testers (existing installs keep running until
their own 90 days are up). So every ~3 months:

```bash
# bump CURRENT_PROJECT_VERSION in project.yml, then
git commit -am "Build N" && git tag v1.0-buildN && git push origin main v1.0-buildN
python3 docs/appstore/testflight-setup.py --submit
```

Builds with significant changes get another Beta App Review; minor ones
usually pass automatically.

This treadmill is the main argument for finishing the App Store listing
instead — it is already staged (app record 6789845288, metadata,
screenshots, privacy, age rating all done) and a shipped listing needs no
quarterly re-upload to stay installable.

## Build ledger

- Build 39 (2026-07-15, commit `c37a245`) — last upload; expired ~2026-10-13.
- Build 40 — first upload to include the Aug 7 work (Top Shelf, favorites,
  last-channel flip, now-playing metadata, audit fixes); `main` @ `dc093dd`.
