# Foretop relay

Passes alerts from Frigate on to Apple, so they reach your iPhone and iPad.

Frigate → encrypted message → relay → Apple → your device, which decrypts it.

The relay can't read alerts. It knows a device's push address, which server entry in the app an alert belongs to, and when one was sent. It stores its own signing secret and a list of addresses that were turned off, and nothing else.

## What you need

- An address with https on port 443 that Frigate can reach. Frigate refuses private addresses, `.local` names and other ports.
- An APNs key: [Apple Developer → Keys](https://developer.apple.com/account/resources/authkeys/list) → **+** → *Apple Push Notifications service*, for both sandbox and production. Download the `.p8` file, which Apple offers only once, and note the key ID.

The key only works for apps from the same developer team. People who install Foretop from the App Store therefore need a relay run by its publisher. People who build the app under their own team need their own.

## Start it

```sh
cp .env.example .env         # fill in the values
cp ~/Downloads/AuthKey_*.p8 apns.p8
chmod 644 apns.p8            # the container runs as its own user
docker compose up -d
curl https://push.example.com/healthz
```

`compose.yml` uses the ready-made image `ghcr.io/robinferch/foretop-relay` for Intel and ARM. `latest` is the newest state of `main`; releases have their number, such as `1.0.0`. To update: `docker compose pull && docker compose up -d`. To build it yourself: `docker build -t ghcr.io/robinferch/foretop-relay .`

Then, in the app: More → Notifications. Enter the address and access key, and send a test.

To ship the app with your relay filled in, set `PUSH_RELAY_URL` in `project.yml`.

## Settings

| Name | Meaning |
| --- | --- |
| `PUBLIC_URL` | The relay's public address |
| `APNS_KEY_ID`, `APNS_TEAM_ID` | From your Apple Developer account |
| `APNS_KEY_FILE` | The `.p8` file, `/run/secrets/apns.p8` by default |
| `APNS_TOPIC` | The app's bundle ID |
| `ACCESS_KEY` | Needed to register a device, if set |
| `TRUST_PROXY` | `true` behind a reverse proxy, so limits count real visitors |
| `DATA_DIR` | Where the secret and the turned-off addresses are kept, `/data` by default |

If you lose the data folder, every device has to turn alerts off and on again.

Run the tests with `go test ./...`.
