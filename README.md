# Photo Deduplicater

A native macOS app that finds near-duplicate photos in your Apple Photos library, the shots you took in quick succession to pick the best one. Click the photo to keep and the others are marked; when you confirm, they move to **Recently Deleted**, where Photos keeps them for 30 days.

## How it works

1. **Batch.** The app reads the next *Photos to analyse* photos (default 500), newest first. Each batch overlaps the previous one by 20 photos, so a run of shots at the boundary isn't split. Videos are skipped, and so are screenshots unless you turn them on.
2. **Group, on-device.** Photos taken within *Photos grouping based on time taken* (default 30 s) of each other are compared with Apple's Vision feature prints. Photos that look alike, or that belong to the same burst, form a group. The similarity threshold is in Settings.
3. **Measure sharpness.** Each photo gets a sharpness score (variance of the Laplacian over its sharpest regions), shown as a meter on every thumbnail.
4. **Ask a model.** Each group goes to a vision model, which checks for motion blur, camera shake and missed focus and suggests the sharpest photo (★). By default this is your local Qwen4 model; you can switch to Claude or compare two models side by side.
5. **You decide.** Click the photo to keep (⌘-click to keep several), or delete the whole group. Nothing is deleted until you click **Move N to Recently Deleted…**, check the summary, and confirm the macOS prompt. That is one confirmation per batch.

Groups you mark **Not Duplicates**, and real near-duplicates you **Ignore** because you want to keep every photo, are remembered and won't come back. Both have their own list in the sidebar, where you can bring a group back. Model answers are cached, so re-analysing doesn't ask again.

## Requirements

- macOS 26 or later, Xcode 26 or later
- For the local model: an OpenAI-compatible vision model server, by default `http://localhost:9931/v1` (llama.cpp `llama-server` with Qwen4-35B-A3B)
- For Claude (optional): a Claude API key from [console.anthropic.com](https://console.anthropic.com). The Claude API is billed per use, separately from a Claude subscription; expect roughly 1–2 cents per group.

## Build and run

1. Open `ApplePhotosDeduplicater.xcodeproj` in Xcode.
2. Select the **ApplePhotosDeduplicater** target › **Signing & Capabilities** and choose your team (a free Personal Team works).
3. Press ⌘R. On the first analysis, macOS asks for access to your Photos library.

### Install a copy for everyday use

```sh
scripts/build-local.sh --install
```

This builds the Release version, signs it for this Mac only (ad-hoc) and installs it in `/Applications`. An ad-hoc signature has no certificate that can expire, and an app you build yourself is never quarantined, so macOS keeps opening it without warnings. After installing a new build, macOS asks for Photos access once more.

## First run: try it safely

**Dry run** is on by default: the app shows what it *would* delete and deletes nothing. To try it:

1. Create an album in Photos with a few near-duplicate shots.
2. In Settings (⌘,) › General, set *Scan* to that album.
3. Analyse, mark some photos and use *Simulate (Dry Run)*.
4. When you're happy, turn off dry run (still on the test album) and delete for real once; check Recently Deleted in Photos.
5. Set *Scan* back to *Entire library*.

## Using the app

| Action | Mouse | Keyboard |
|---|---|---|
| Keep only this photo (marks the rest) | Click it | ← → to choose, Return |
| Keep several photos | ⌘-click each | ⌘Return |
| Delete the whole group | *Delete Both* / *Delete All* | D |
| Move between groups | Scroll | ↑ ↓ |
| Look closer | Double-click | Space |
| Keep every photo of a group | *Ignore* | I |
| Not duplicates | *Not Duplicates* | N |
| Next batch | *Next Batch* | ⌘R |
| Stop | *Stop* | ⌘. |

The sidebar filters the current batch (to review, marked, not duplicates) and lists earlier batches. The **model menu** in the toolbar switches between *Qwen4 (local)*, *Claude Sonnet 5*, *Claude Sonnet 5.5* and *Apple sharpness only*. Under *Compare With* you can pick a second model; each group then shows both picks, and the status bar keeps a tally of how often they agree.

### Favourites and albums

With *Move favourites and albums to the photo you keep* on (the default), the kept photo becomes a favourite if any deleted photo was one, and is added to the regular albums the deleted photos were in. This happens in the same change as the deletion, so if you decline the macOS prompt, nothing changes.

## Privacy

Photo analysis runs on your Mac. With Qwen4, the images also stay on your Mac. With a Claude model, the photos of each group are sent, downscaled to 1024 px, to the Claude API. The API key is stored in your keychain.

State (progress, "not duplicates" decisions, cached model answers and a log of deletions) is saved in `~/Library/Containers/com.gerb030.ApplePhotosDeduplicater/Data/Library/Application Support/ApplePhotosDeduplicater/state.json`.

## Tests

```sh
xcodebuild test -project ApplePhotosDeduplicater.xcodeproj -scheme ApplePhotosDeduplicater -destination 'platform=macOS'
```

To also run the live test against the local Qwen server, set `TEST_RUNNER_QWEN_LIVE=1`.

## Project layout

```
ApplePhotosDeduplicater/
  App/        app entry point and menus
  Model/      settings, groups, and the session that runs a batch
  Services/   PhotoKit access, Vision analysis, grouping, keychain, saved state
  Judges/     Qwen (OpenAI-compatible), Claude (Messages API) and Apple sharpness judges
  Views/      SwiftUI views
ApplePhotosDeduplicaterTests/   unit tests and sample images
Config/       entitlements and Info.plist additions
```
