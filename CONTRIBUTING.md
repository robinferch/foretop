# Contributing

Bug reports and pull requests are welcome. For a larger change, open an issue first so nobody works for nothing.

Leave addresses, passwords and pictures of other people out of issues.

## Project

`project.yml` describes the Xcode project. Run `xcodegen` after adding or moving files. Don't commit `Foretop.xcodeproj`.

New text in the app goes through `String(localized:)` or SwiftUI's `Text` and needs a German translation in `Localizable.xcstrings`. German uses "du".

## Tests

`ForetopTests` run without a server. Some tests and all UI tests need one and are skipped otherwise. Give them a Frigate server **you don't mind changing**: they edit its settings, create users and delete objects.

Set the variables with the `TEST_RUNNER_` prefix, which `xcodebuild` removes:

| Variable | |
| --- | --- |
| `LAB_OPEN_URL` | The server without login, Frigate's port 5000 |
| `LAB_HEADER_URL`, `LAB_HEADER_NAME`, `LAB_HEADER_VALUE` | The server behind a proxy that asks for this header |
| `LAB_MTLS_URL`, `LAB_P12`, `LAB_P12_PASSWORD` | The server behind a proxy that asks for a client certificate, the .p12 file as Base64 |
| `LAB_USER`, `LAB_PASSWORD` | An admin account |
| `DEMO_URL` | The demo server, for the test that loads the picture of an alert |

```sh
export TEST_RUNNER_DEMO_URL=http://127.0.0.1:15200
xcodebuild test -project Foretop.xcodeproj -scheme Foretop \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:ForetopTests
```

`AccessibilityTests` runs Apple's accessibility audit on the main screens. It needs the demo server in `STORE_URL`.

`StoreTests` takes the App Store pictures, see `Marketing/AppStore/README.md`.

The relay: `cd relay && go test ./...`. The demo: `cd demo && npm test`, with `npm start` running.
