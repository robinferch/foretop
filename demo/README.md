# Demo server

App Review needs a server to sign in to, because Foretop shows nothing without one. This one answers like Frigate 0.18, plays stock footage as if it were live, and has no camera and no private picture in it.

| | |
| --- | --- |
| Plain address | https://foretop-demo.vercel.app |
| Address behind a header, like an access proxy | https://foretop-demo-proxy.vercel.app |
| Accounts | `reviewer` (admin) and `guest` (viewer), same password |

The passwords aren't in this repository. They are in Vercel's environment variables and in `demo/.env.demo` on the computer the demo was set up on.

## How it works

Five cameras show a front path, a door, a gate, a garden and a pool. A courier comes by about every 100 minutes and a cat about every two hours. The server works out from the clock what each camera shows at any second, so live video, recordings, timeline, alerts and search always agree, and nothing runs in between. That's why it needs no database, never fills up, and can stay on for free.

Everything can be changed and deleted. A change lasts as long as Vercel keeps the function running, usually a few minutes, so one reviewer doesn't leave a mess for the next.

## Plan for App Review

**Before each submission**

1. If anything changed, deploy it: pushing to `main` does that and runs the checks, once `VERCEL_TOKEN` is set up as described in [CONTRIBUTING.md](../CONTRIBUTING.md#pipelines). By hand: `vercel deploy --prod` in this folder.
2. Run the checks against it:
   ```sh
   set -a; . ./.env.demo; set +a
   DEMO_URL=https://foretop-demo.vercel.app npm test
   ```
3. Sign in once with the build you submit, on a device with mobile data only.

**In App Store Connect, under App Review Information**

- Turn on "Sign-in required". User name `reviewer`, password from `.env.demo`.
- Notes: [`fastlane/metadata/review_information/notes.txt`](../fastlane/metadata/review_information/notes.txt). Add the value of `DEMO_HEADER` at the end.
- Attach a screen recording of an alert arriving and being opened. The demo can't send alerts, and reviewers often ask about things they can't trigger.

**During review and after**

- Leave the demo on. Every update is reviewed again, and Apple may look at an app that is already in the store.
- If a review is rejected because the server didn't answer, check the deployment in Vercel, run the checks again and reply in App Store Connect. A new build isn't needed.
- Change the password after a release if you like. Then change it in App Store Connect and in the GitHub secret `DEMO_PASSWORD` too:
  ```sh
  vercel env rm DEMO_PASSWORD production && vercel env add DEMO_PASSWORD production && vercel deploy --prod
  ```

**If Vercel fails**

`npm start` runs the same server on any computer with Node. Behind a tunnel or reverse proxy with https it can take over in minutes; set `DEMO_PASSWORD` and `DEMO_SECRET` first.

**What the demo can't show**

- Alerts. They need a relay with the publisher's APNs key and a Frigate that sends them.
- Talking through a camera and moving it. The footage has neither.
- Live video breaks off after five minutes, Vercel's limit for one connection. The app reconnects by itself.

Vercel's free plan is for non-commercial use. If Foretop ever costs money, the demo has to move to a paid plan.

## Work on it

```sh
npm install
./build.sh     # downloads the footage and prepares the video, needs ffmpeg
npm start      # http://127.0.0.1:15200, reviewer / demo
npm test
```

`/stage?path=0&garden=-60` on the local server lets the courier arrive now and the cat a minute ago. The App Store pictures use it.

`recorder/` runs a real Frigate on the footage and `record.mjs` copies its answers to `data/`. Do that again when Frigate changes its API.

Footage: [Mixkit](https://mixkit.co/license/#videoFree) videos 31136, 31155, 31297, 33152 and 47286.
