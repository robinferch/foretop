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

## Pipelines

| Workflow | Runs | Does |
| --- | --- | --- |
| App | on pull requests and `main` | Tests the demo server, builds the app and its tests, checks translations, makes a release build |
| Simulator tests | every Monday, by hand and before TestFlight | Runs the unit and accessibility tests. Takes half an hour or more |
| Relay | when `relay/` changes | Tests the relay and starts its image. On `main` it publishes `ghcr.io/robinferch/foretop-relay:latest` |
| Website | when `docs/` changes | Checks the pages and their links. On `main` it publishes them |
| Demo | on `main`, when `demo/` changes | Deploys the demo server and tests it. Skipped without `VERCEL_TOKEN` |
| TestFlight | by hand | Runs the two workflows above, signs the app, uploads it to App Store Connect and waits until Apple has processed it. It doesn't submit it for review |

The tests that need a real Frigate server don't run there. Run them yourself before a release.

A numbered relay image: `git tag relay-v1.0.0 && git push origin relay-v1.0.0`.

Secrets and variables, set with `gh secret set <name>` and `gh variable set <name>`:

| Name | For | |
| --- | --- | --- |
| `VERCEL_TOKEN` | Demo | [Vercel → Tokens](https://vercel.com/account/settings/tokens) |
| `VERCEL_ORG_ID`, `VERCEL_PROJECT_ID` | Demo | In `demo/.vercel/project.json` after `vercel link` |
| `DEMO_PASSWORD` | Demo | The demo's password |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY` | TestFlight | A team key with the Admin role from [App Store Connect → Integrations](https://appstoreconnect.apple.com/access/integrations/api). `gh secret set ASC_PRIVATE_KEY < AuthKey_….p8` |
| `PUSH_RELAY_URL` (variable) | TestFlight | The relay the app comes with |

TestFlight also needs the app to exist in App Store Connect, and these [identifiers](https://developer.apple.com/account/resources/identifiers/list), because an API key can't register app groups:

- App group `group.de.robinferch.foretop`
- App ID `de.robinferch.foretop` with Push Notifications and that app group
- App ID `de.robinferch.foretop.notifications` with that app group
