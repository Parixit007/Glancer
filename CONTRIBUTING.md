# Contributing

## Layout

| Path | What's there |
| --- | --- |
| `Sources/GlancerCore` | Pure logic: shapes, picture geometry, window placement, Snap rendering. Unit tested. |
| `Sources/Glancer` | The app: camera, microphone, windows, settings. |
| `Tests/GlancerCoreTests` | Tests of the logic. |
| `Tests/GlancerTests` | Tests of the app: each feature alone, and features together. They open real windows for about a minute, with a drawing instead of the camera and settings of their own. |
| `scripts` | `build-app.sh` makes the app, `package.sh` makes the release files, `release.sh` publishes them, `stats.sh` shows download counts, `try-update.sh` rehearses an update, `sign-update.swift` signs releases. |

Run all tests with `swift test`, or only the quick ones with `swift test --filter GlancerCoreTests`.

If something can be worked out without a window or a camera, put it in `GlancerCore` and test it.

Write `@ViewState` instead of `@State`. [ViewState.swift](Sources/Glancer/ViewState.swift) explains why.

## Running without a camera

These environment variables work with `open --env NAME=value dist/Glancer.app`:

| Variable | Effect |
| --- | --- |
| `GLANCER_DEMO=1` | Shows a drawing instead of the camera, and a pretend microphone. `denied`, `none`, `failed` and `starting` show those problems instead. `moving` sends the drawing through the same steps as a camera's frames. |
| `GLANCER_OPEN=mirror` | Opens the mirror at launch. `settings:mirror` opens that Settings pane; the others are `general`, `camera`, `snaps`, `icons` and `about`. `update` looks for a new version and shows it, and `install-update` also installs it. |
| `GLANCER_UPDATES=file:///path/latest.json` | Reads the newest release from a file instead of GitHub. |
| `GLANCER_DEFAULTS=glancer.dev` | Uses separate settings, so yours stay as they are. |
| `GLANCER_ANALYTICS_KEY=A-DEV-0` | Shows the usage question, and sends counts to an Aptabase on this Mac (`localhost:3000`) instead of the real one. |
| `GLANCER_PIN_CONTROLS=1` | Shows the controls without pointing at the mirror. |
| `GLANCER_SAVE_VIEW=/path/file.png` | With `GLANCER_OPEN=mirror`, draws the mirror into a file. The README's pictures are made this way. |

Please don't put pictures of real people in the repository. The drawing is there for that. The one exception is `Support/thanks.jpg`, the maker's own photo on the About page.

The icons are drawn in [AppIcon.swift](Sources/Glancer/AppIcon.swift). After changing them, make the README's picture again:

```bash
dist/Glancer.app/Contents/MacOS/Glancer --write-icon-sheet docs/icons.png
```

## Counting downloads and use

GitHub counts downloads by itself. `scripts/stats.sh` lists them for each release, with stars, visits and clones.

Counting use needs a free [Aptabase](https://aptabase.com) account and its app key, which looks like `A-EU-0123456789`. Set it when you make a release. Glancer then asks people whether they want to share counts:

```bash
GLANCER_ANALYTICS_KEY=A-EU-0123456789 scripts/release.sh
```

The key isn't a secret: it is inside every copy of the app, and can only add counts. Without one, Glancer has nothing to send to and doesn't ask. What is counted is in [Usage.swift](Sources/GlancerCore/Usage.swift). If you add to it, also change the Privacy section of the README, and never add anything that could identify a person.

## Updates

Glancer reads the newest release from the repository named in `GlancerRepository` in [Info.plist](Support/Info.plist). It installs `Glancer-<version>.zip` only if `Glancer-<version>.zip.sig` was made with the private half of `GlancerUpdateKey`. Try it out, with a pretend release and a throwaway key:

```bash
scripts/try-update.sh
```

`scripts/package.sh` signs with the private key in `~/.glancer-update-key`. Never commit that file or put it on GitHub, so that someone who gets into the account still can't send out updates. Keep a copy somewhere safe: without it, the Glancers that people have can't be updated anymore.

If you publish your own version of Glancer, change `GlancerRepository`, `GlancerUpdateKey` and the bundle identifier. Otherwise it would replace itself with this one. `swift scripts/sign-update.swift new-key` makes a key.

## Releasing

1. Change `VERSION`.
2. Commit and push to `main`.
3. Publish. This tests, builds, signs and uploads the release, and makes the tag:

```bash
scripts/release.sh notes.md
```

Without a notes file, GitHub lists the changes itself.

To sign with a Developer ID, set `SIGN_IDENTITY` when you run the scripts. Notarizing isn't automated yet.
