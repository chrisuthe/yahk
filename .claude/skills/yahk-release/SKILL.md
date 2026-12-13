---
name: yahk-release
description: Cut a YAHK release end-to-end — bump the pubspec version, commit, tag and push to BOTH release homes (Gitea + GitHub), verify each platform's CI fired, write the release notes onto both releases, and publish the wiki when docs changed. Use when asked to release YAHK, cut a version, or publish a new build.
---

# Cut a YAHK release

YAHK ships from two homes and Pi devices update from one or the other:

- Gitea  → `registry.home.chrisuthe.com/chris/yahk` (Gitea Actions)
- GitHub → `github.com/chrisuthe/yahk` (GitHub Actions)

Each platform's workflows build the flutter-pi bundle and publish a release on
`push: tags: ['v*']`, but a tag only fires CI on the remote it was pushed to.
`scripts/release.sh` always pushes the tag to both. This runbook wraps that with
the version bump, the branch push, CI verification, the release notes, and the
wiki publish.

Run this from the project root, from a clean `main` that already has the changes
you want to release merged in.

## 1. Start from a clean, current main

```bash
git checkout main
git pull
git status              # must be clean
```

If the tree is dirty or you're not on `main`, stop — `release.sh`'s preflight
guards will refuse anyway.

## 2. Pick the new version

Read the current version and choose the next one:

```bash
grep '^version:' pubspec.yaml
```

Bump per the change (patch for fixes, minor for features). The release below uses
`X.Y.Z` — substitute the real version.

## 3. Bump, commit, tag, and push the tag to both remotes

`release.sh --bump` edits `version:` in `pubspec.yaml`, commits it, creates the
`vX.Y.Z` tag, and pushes the tag to **both** remotes (firing each platform's
release build):

```bash
./scripts/release.sh --bump X.Y.Z
```

If the version is already bumped and committed, run `./scripts/release.sh` with no
args (it tags `v<version from pubspec>`). The script refuses on a dirty tree, off
`main`, or if the tag already exists on a remote.

## 4. Push main to both remotes

`release.sh` pushed the **tag** but not the branch ref — so the bump commit isn't
on either remote's `main` yet, and the `push: branches: [main]` CI hasn't fired.
Level the branch on both homes:

```bash
./scripts/sync-remotes.sh
```

Confirm it ends with `Done. Both remotes are level on main.` (See the
`yahk-sync-remotes` skill for the remote-naming caveat.)

## 5. Verify both platforms' CI fired

Builds take **several minutes**, so a run that's `in_progress` right after the
push is expected — surface the run URLs and status; "green" may be a follow-up
check rather than a blocking wait.

**GitHub:**
```bash
gh run list --repo chrisuthe/yahk --limit 5
gh release view vX.Y.Z --repo chrisuthe/yahk --web   # once the build publishes
```

**Gitea** (`tea` 0.12 has no runs subcommand — use `api` for run status and
`releases` to confirm the artifact published):
```bash
tea api repos/chris/yahk/actions/tasks        # run status on the Gitea instance
tea release list --repo chris/yahk            # the release build publishes vX.Y.Z here
```

Report: both tags pushed, both CI runs started (with URLs), and whether each
release has published yet. If a run failed, surface the failing job — don't call
the release done.

## 6. Write the release notes onto both releases

CI publishes each release with a placeholder: an empty body on GitHub, the stub
`YAHK vX.Y.Z release` on Gitea. Neither platform can write the notes itself.
PRs merge on Gitea, so GitHub's generated notes see almost none of them, and
Gitea has no generator. The notes are written by hand, once, and applied to both.

**Wait until both releases exist.** Each workflow creates its own release, and
the Gitea job's `POST /releases` fails if one is already there, so creating a
release early to hold the notes breaks the build. Edit, never create.

Draft from the commits since the previous tag. Read the diffs and the touched
`docs/wiki/` pages, not just the subject lines:

```bash
PREV=$(git describe --tags --abbrev=0 vX.Y.Z^)
git log --no-merges --format='%h %s' "$PREV"..vX.Y.Z
git diff --stat "$PREV" vX.Y.Z -- docs/wiki
```

Format (v2.9.0 and v2.10.0 are the models: `gh release view v2.10.0 --repo chrisuthe/yahk`):

```markdown
## What's New in YAHK vX.Y.Z

> *Yet Another Home Kiosk — Yahkity Yahk, don't send data back.*

### <Theme>
- **<Feature name>:** <what changed for someone using the kiosk, and why it matters>
```

- Group by theme, not by commit. Write for kiosk users.
- Every bullet traces to a commit in the range. Leave out test-only commits,
  lint and theme-guard fixes, and the version bump.
- Report a dependency by its net change against the previous tag, not the churn
  in between (`git diff "$PREV" vX.Y.Z -- .github/workflows pubspec.yaml android/`).
- Don't claim hardware verification that `docs/specs/` doesn't record.
- No `#NNN` references and no PR links. PR numbers are Gitea's, and GitHub
  links `#NNN` to whatever unrelated PR or issue has that number there.

Save the notes to a file outside the repo and apply the same body to both
homes. Both commands leave the assets alone.

**GitHub:**
```bash
gh release edit vX.Y.Z --repo chrisuthe/yahk --title "YAHK vX.Y.Z" --notes-file "$NOTES"
```

**Gitea:**
```bash
ID=$(tea api repos/chris/yahk/releases/tags/vX.Y.Z | jq .id)
jq -n --rawfile body "$NOTES" '{name: "YAHK vX.Y.Z", body: $body}' \
  | tea api -X PATCH "repos/chris/yahk/releases/$ID" -d @-
```

Read both back and compare. The bodies must match and each release must still
list its assets (bundle + `.sha256`, and the APK + `.sha256` when the Android
build passed):

```bash
gh release view vX.Y.Z --repo chrisuthe/yahk --json name,body,assets \
  -q '.name, (.assets[].name), .body'
tea api repos/chris/yahk/releases/tags/vX.Y.Z | jq -r '.name, (.assets[].name), .body'
```

If a release job is re-run after this, check the bodies again.

## 7. Publish the wiki if docs changed

If this release changed anything under `docs/wiki/`, mirror it to both wikis:

```bash
./scripts/publish-wiki.sh
```

Skip this when no wiki pages changed.

## Done when

Both remotes carry the `vX.Y.Z` tag and a level `main`, both platforms' CI has
fired (URLs surfaced), both releases are titled `YAHK vX.Y.Z` and carry the same
hand-written notes with their assets intact, and the wiki is published if docs
changed. If a build is still running, the release is not done: the notes step
is still owed.
