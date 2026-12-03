---
name: release
description: Ship an ntfy Client release (patch, minor or an exact version) to GitHub and Homebrew, or the Mac App Store when asked.
argument-hint: "[patch|minor|1.2.3] [github|appstore|all]"
---

# Release ntfy Client

`Scripts/release.sh` tests, builds, signs, notarizes, tags and publishes; its header is the reference for its options. This skill covers what goes around it.

Being asked for a release is the go-ahead to push to `main` and publish. Stop only for the decisions marked **ask**.

## 1. Pick the version and target

```sh
git fetch --tags origin
git tag -l 'v*' --sort=-v:refname | head -1
git log --oneline v<last>..origin/main
```

- **Version**: patch for fixes, minor for new features. With no version given, choose from the changes and say which you chose. `1.0.0` is **ask**.
- **Target**: `github` unless the App Store is mentioned. `github` also updates existing installs through Sparkle and bumps the Homebrew cask.

Read the diff of any commit whose message is vague. **ask** if nothing a user would notice has changed.

Done when every commit since the last tag is either in your list of user-visible changes or deliberately left out (scripts, docs, tests).

## 2. Write the notes

Start from `origin/main`: the release is `main` plus one notes commit. If `git log origin/main..HEAD` shows other work, **ask** whether it ships too.

- `CHANGELOG.md`: a `## <version>` section above the previous one, covering every user-visible change. The rules are at the top of the file.
- `release/notes/<version>.md`: the highlights, for Sparkle's update window. Model it on the latest file there.

A fix reads as what works now, not as the bug.

## 3. Land it on main

Commit both files as `Add release notes for <version>`, then:

```sh
git push origin HEAD:main
```

This works from any worktree. If it's rejected because `main` moved, fetch, rebase, and check whether the new commits need notes.

Done when `git status --porcelain` is empty and `HEAD` equals `origin/main`.

## 4. Run it

`Scripts/release.env` is gitignored, so a new worktree doesn't have it. Copy it from one that does:

```sh
git worktree list --porcelain | sed -n 's/^worktree //p' | while read -r w; do ls "$w/Scripts/release.env" 2>/dev/null; done
```

Run `Scripts/release.sh <version> <target>` in the background; notarization takes several minutes. Leave `HEAD` where it is until the script exits: it tags whatever `HEAD` is at the end.

Done when the log ends with `==> Released ntfy Client <version>`.

### When it fails

- **Before `==> Tagging`**: no GitHub release or tag exists yet. Fix the cause and rerun. If the App Store upload already succeeded, rerun with `github` only.
- **After the tag, before the release is public**: check `gh release view v<version> --json isDraft`. Delete a leftover draft with `gh release delete v<version>` (keep the tag), then rerun from the same commit with `github`.
- **After the release is public**: don't rerun. Finish what's left by hand, usually `version` and `sha256` (of the `.zip`) in `Casks/ntfy-client.rb` in `cmer/homebrew-tap`.
- **A bug in a published release**: ship a new patch version. Installed copies may already have the old one.

## 5. Verify it's live

For `github` or `all`:

```sh
gh release view v<version> --json isDraft,url,assets --jq '.isDraft, .url, .assets[].name'
curl -sL https://github.com/cmer/ntfy-macos/releases/latest/download/appcast.xml | grep shortVersionString
gh api repos/cmer/homebrew-tap/contents/Casks/ntfy-client.rb -H 'Accept: application/vnd.github.raw' | grep -E 'version|sha256'
```

Done when the release isn't a draft and has the `.dmg`, `.zip`, `SHA256SUMS.txt` and `appcast.xml`, and the appcast and cask both show the new version.

For `appstore` or `all`, the build appears in TestFlight in 5 to 30 minutes, and Carl submits it for review in App Store Connect.

## Report

The version, the release link, what the notes say, and anything that failed or was skipped.
