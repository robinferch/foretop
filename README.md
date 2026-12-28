<img src="docs/assets/icon.png" width="88" height="88" alt="">

# Foretop

[![App](https://github.com/robinferch/foretop/actions/workflows/app.yml/badge.svg?branch=main)](https://github.com/robinferch/foretop/actions/workflows/app.yml) [![Relay](https://github.com/robinferch/foretop/actions/workflows/relay.yml/badge.svg?branch=main)](https://github.com/robinferch/foretop/actions/workflows/relay.yml)

A native iPhone and iPad app for [Frigate](https://frigate.video), the network video recorder you host yourself.

<img src="docs/assets/en-ipad.webp" width="830" alt="Foretop on iPad with six live cameras">

[Website](https://robinferch.github.io/foretop/) · [Support](https://robinferch.github.io/foretop/support.html) · [Privacy policy](https://robinferch.github.io/foretop/privacy.html)

Foretop is an independent project. It isn't made by or affiliated with Frigate, Inc.

## What it does

- **Live:** all cameras or a camera group, Birdseye, full screen, zoom, sound, Picture in Picture, pan/tilt/zoom, two-way audio
- **Review:** alerts, detections and motion, with a timeline you drag to run through a day
- **Explore:** tracked objects with picture, clip and path, search by description or similarity
- **Exports:** clips, time-lapses and cases
- **Faces, classification and license plates**
- **Settings:** everything in Frigate's settings, for all cameras or one, zones and masks, users and roles, triggers, camera setup, the configuration file, logs and system statistics
- **Alerts** as notifications with a picture, encrypted from server to device, through [a relay you can run yourself](relay)
- English and German

### Getting to your server

- Frigate login, or none
- Your own headers with every request, before the Frigate login, for Cloudflare Access, Authelia, Pangolin and similar proxies
- Client certificates (mTLS)
- Self-signed certificates, after you confirm the fingerprint
- A second address for your home network

## Requirements

- Frigate 0.18
- iOS or iPadOS 26

## Building

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen
open Foretop.xcodeproj
```

To run it on your own device, change `DEVELOPMENT_TEAM` and `APP_BUNDLE_ID` in `project.yml`.

[CONTRIBUTING.md](CONTRIBUTING.md) explains the tests.

## In this repository

| Folder | |
| --- | --- |
| `Foretop` | The app |
| `NotificationService`, `Shared` | Decrypts alerts and adds their picture |
| `relay` | Passes alerts from Frigate to Apple (Go) |
| `demo` | A stand-in for a Frigate server, for reviews, pictures and trying the app |
| `Marketing/AppStore`, `fastlane/metadata` | App Store pictures, videos and texts |
| `docs` | The website, made by `scripts/site.mjs` |

## License

[MIT](LICENSE). The licenses of the parts Foretop uses are in [Licences.md](Foretop/Resources/Licences.md) and in the app. Frigate is a trademark of Frigate, Inc.
