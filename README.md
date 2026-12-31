# Glancer

A free, open-source mirror for your Mac's menu bar. Click once to check your camera and microphone before a call, then click away.

Every feature is included. There is no paid tier and no account.

[![Downloads](https://img.shields.io/github/downloads/Parixit007/Glancer/total)](https://github.com/Parixit007/Glancer/releases)

<p>
  <img src="docs/window.png" height="150" alt="Glancer as a rounded floating window">
  <img src="docs/circle.png" height="150" alt="Glancer as a circle">
  <img src="docs/heart.png" height="150" alt="Glancer cut to a heart shape">
  <img src="docs/snap.png" height="150" alt="A Snap in an instant-photo frame with the date and a drawn heart">
</p>

## What it does

- **One click to look.** Open it from the menu bar, a keyboard shortcut, or by clicking the notch.
- **Popover or floating window,** in the size you like. Drag the popover off the menu bar and it becomes a window. The window stays on top, over full-screen apps too, and opens in the spot and on the display you pick.
- **Shapes.** Rectangle with adjustable corners, circle, pill, arch, hexagon, flower, heart and star, with an optional border. They open under the menu bar icon too.
- **Picture controls.** Mirror, zoom up to 4×, choose which part to show, and freeze the picture to look closely. Center Stage on cameras that have it.
- **Filters.** Natural, colorful, vivid, warm, amber, gold, cool, black and white, noir, cartoon and sketch, live in the mirror and in your Snaps.
- **Mic check.** Tells you whether your microphone is picking you up.
- **Snaps.** Take a photo, draw on it, add the date or a caption, then save, copy or share it, also to Photos.
- **Reactions.** Buttons for macOS reactions such as balloons, confetti and hearts.
- **Icons.** Thirteen for the menu bar and ten for the app.

<img src="docs/icons.png" width="720" alt="Glancer's ten app icons">

While the mirror is in front: <kbd>Space</kbd> takes a Snap, holding <kbd>H</kbd> freezes the picture, <kbd>F</kbd> flips, <kbd>+</kbd> <kbd>−</kbd> <kbd>0</kbd> zoom, <kbd>Esc</kbd> closes.

## Install

Needs macOS 14 or later, on Apple silicon or Intel.

1. Download the `.dmg` from the [newest release](https://github.com/Parixit007/Glancer/releases/latest) and drag Glancer to Applications.
2. Open it. Glancer isn't notarized by Apple, so macOS will block it the first time.
3. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

You can avoid that step by building it yourself.

If another app already uses the notch, such as Boring Notch, clicking the notch opens that app instead. Use the menu bar icon or a keyboard shortcut.

## Updates

Glancer tells you when a new version is available. One click installs it and opens Glancer again. macOS may ask for the camera again afterwards, because Glancer isn't signed with an Apple certificate.

Glancer looks for new versions once a day. You can turn that off in **Settings → General**. It installs only updates that are signed with the maker's own key.

## Build

You need Apple's Command Line Tools (`xcode-select --install`). Xcode isn't required.

```bash
scripts/build-app.sh
```

```bash
open dist/Glancer.app
```

## Privacy

Glancer asks for two permissions: the camera, and the microphone if you use mic check. The camera runs only while the mirror is open, and the microphone only while mic check is on. Sound is measured and discarded. Snaps are saved only when you save them, or automatically if you turn that on. Pictures and sound never leave your Mac.

**Usage counts are off unless you turn them on.** If you do, Glancer sends [Aptabase](https://aptabase.com) that it was started, and once a day how often you opened the mirror, took a Snap and used a reaction, whether you use the popover or the window, its shape, and whether mic check is on. With that go the versions of Glancer and macOS, your language, and whether your Mac has Apple silicon. There is no ID for you or your Mac. Settings shows exactly what is sent. Aptabase sees your internet address when the counts arrive, as every website does, and uses it to work out your country and region.

Counting needs an Aptabase key. The released versions have none so far, and neither do copies you build yourself, so they don't ask and don't send counts.

**Looking for updates** means asking GitHub for the newest version, once a day. GitHub sees your internet address, as every website does. Glancer sends nothing else about you or your Mac.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Bug reports and pull requests are welcome.

Glancer is an independent project written from scratch. It isn't affiliated with any other camera app.

## License

[MIT](LICENSE), except for the photo in `Support/thanks.jpg`. If you publish your own version of Glancer, please leave that out.
