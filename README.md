<p align="center"><img src="StrandiOS/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png" alt="Rhova" width="112"></p>

<h1 align="center">Rhova</h1>

Rhova reads a WHOOP strap you own over Bluetooth and works out recovery, effort, sleep and training on your iPhone.
There is no account and no server.

It is a personal, non-commercial fork of [NOOP Forge](https://github.com/DX23876/noop_forge) 13.1.1 by DX23876, which builds on
[NOOP](https://github.com/ryanbr/noop) by ryanbr and its contributors. Nearly everything here is their work.
See [ATTRIBUTION.md](ATTRIBUTION.md).

## What is different from NOOP Forge

- A much smaller app: pictures are built for one phone, and the debug symbol table is removed.
- The coach sees every night from the strap: bedtime, wake time, naps, and when each sleep stage happened.
- The coach answers in the language you write in.
- An exported log shows whether the widgets can read the app's data.

## Install with SideStore

This source has the app under its earlier name, Pulsar, up to 13.3.0. Rhova itself is installed through TestFlight, by its owner only.
Add the source, then install Pulsar from it:

```text
https://raw.githubusercontent.com/thanasud/pulsar/main/altstore-source.json
```

When SideStore asks about app extensions, keep them. The widgets need them.

> [!IMPORTANT]
> The pictures are built for the **iPhone 16 Pro on iOS 26 or later** only. On any other device, use
> [NOOP Forge](https://github.com/DX23876/noop_forge) instead.

> [!WARNING]
> Keep the strap away from the official WHOOP app. It updates the strap's firmware by itself, and some versions are reported to
> hold data back from independent apps.

## License

[PolyForm Noncommercial 1.0.0](LICENSE). Keep the required notices in [NOTICE](NOTICE) in every copy. Please also read
[DISCLAIMER.md](DISCLAIMER.md) and [TERMS.md](TERMS.md). Rhova is not affiliated with, endorsed by or sponsored by WHOOP, Inc.,
and it is not a medical device.
