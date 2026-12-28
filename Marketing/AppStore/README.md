# App Store pictures and videos

Everything here shows the real app on the demo server in `demo/`. The texts are in `fastlane/metadata`.

| In `export/en-US` and `export/de-DE` | Size | Where it goes in App Store Connect |
| --- | --- | --- |
| `01` to `09` | 1320 × 2868 | Screenshots, iPhone 6.9" |
| `ipad-01` to `ipad-05` | 2752 × 2064 | Screenshots, iPad 13" |
| `preview-iphone.mp4` | 886 × 1920, 29.5 s | App preview, iPhone 6.9" |
| `preview-ipad.mp4` | 1600 × 1200, 29.8 s | App preview, iPad 13" |
| `header.mp4`, `header.png` | 3840 × 1646, 15 s | Header of the product page |
| `search.mp4` | 3240 × 2160, 15 s | Search results |
| `universal.png` | 5244 × 2950 | Universal image |

Upload the pictures in the order of their numbers: graphics run from one into the next.

`header.mp4` and `search.mp4` loop without a visible seam and have no sound. Choose a poster frame at about 12 seconds, when both devices are in the picture. The videos aren't in the repository because of their size; `video.sh` makes them.

## Making them again

1. `cd demo && npm install && ./build.sh && npm start`
2. `xcodegen`, then `IPHONE=<udid> IPAD=<udid> ./capture.sh` with an iPhone and an iPad simulator. Leave the computer alone meanwhile; the recordings run in real time.
3. `./export.sh` for the pictures, `./video.sh` for the videos. They need Chrome, ffmpeg and Node.

| To change | Look in |
| --- | --- |
| Headlines, positions and graphics of the pictures | `slides.js` (open `index.html?strip=iphone` to see them side by side) |
| Cuts of the app previews | `video.sh` |
| The header film | `video/src`, with `npm run studio` in `video/` |

## Style

One plain sentence per picture, in sentence case, in the system font. Solid brand colors. Devices stand straight and show an untouched screen, except for the dots in secret fields, which the simulator leaves out. Graphics repeat something the app does: a detection box, the timeline, an alert, a zone. No badges, ratings, prices or web addresses.

The film is made with [Remotion](https://www.remotion.dev), which is free for individuals and companies of up to three people. Footage: [Mixkit](https://mixkit.co/license/#videoFree). The people and the cat in `assets/art` are cut out of the same scenes.

## App privacy

Answer "Data Not Collected". The app sends data only to the server the person enters, and alerts pass through a relay encrypted and aren't kept.

## Other answers in App Store Connect

- Category: Utilities. Second category: Photo & Video.
- Age rating: no to everything. The app shows only the person's own cameras.
- Encryption: only what iOS provides and standard algorithms, exempt. `ITSAppUsesNonExemptEncryption` is already set to false.
- Third-party content: yes, with permission. Setting names and their translations come from Frigate under the MIT license.
- Review notes and the demo account: see `demo/README.md`.
