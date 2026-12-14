# fantom's livekit

livekit (the Python package) 1.3.0, plus one patch, built for fantom's avatar containers. Nothing here goes back to
LiveKit.

## Why

The avatar's video is published with simulcast: full, half and quarter size, all at 25 fps, and LiveKit's server
sends each viewer the layer its connection can take. LiveKit's Rust core accepts custom layers
(`TrackPublishOptions.simulcast_layers`), but the Python package's bridge to it (livekit-ffi) never passes them, so
stock livekit only gives its default layers (180p at 15 fps and 360p at 20 fps).

`simulcast-layers.patch` (on rust-sdks `c0de3bc`, the commit livekit 1.3.0 pins) adds
`repeated SimulcastLayer simulcast_layers = 1001` to the FFI's `TrackPublishOptions` and passes it to the Rust core.
Field number 1001 so it never collides with a field LiveKit adds later.

## Branch and releases

- `main` is the release branch (as in homingos/fantom-sdk): LiveKit's tag `rtc-v1.3.0` + `fantom/` + our two
  workflows. LiveKit's own workflows are removed, so only ours run. Don't "Sync fork" with LiveKit's main: this
  `main` is not theirs.
- Changes go in by pull request into `main`. CI (`fantom-ci.yml`) checks the patch still applies and the protos
  compile.
- **Merging a PR into `main` (by the release owner) releases** (`fantom-wheel.yml`): `fantom/build.sh` builds
  `livekit-1.3.0+fantom.N` and it is attached to a GitHub Release tagged `rtc-v1.3.0-fantom.N` (N counted from the
  existing tags). A run by hand (Actions → Release → Run workflow) releases `main` as it is.
- fantom-inference pins the tag (`infra/image.py` `LIVEKIT_REF`) and `scripts/fetch_sdk.sh` downloads the wheel.

## Moving to a newer livekit

1. Branch from the new `rtc-vX.Y.Z` tag, bring `fantom/` and the workflows over (a PR into `main`).
2. Re-apply the patch to the rust-sdks commit that tag pins (`git -C livekit-rtc/rust-sdks apply`), fix any
   conflict, and regenerate `simulcast-layers.patch` with `git diff -- livekit-ffi`.
3. Update the pinned commit and `BASE_VERSION` in `build.sh`. Merging releases `rtc-vX.Y.Z-fantom.1`.
