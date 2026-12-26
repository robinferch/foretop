# Privacy policy

For the Foretop app for iPhone and iPad and for this website. Last changed on 26 December 2026.

**In short:** Foretop connects to the Frigate servers you add. It has no account, no advertising and no analytics. The publisher doesn't receive your video, your sign-in details or information about how you use the app.

## Who is responsible

Robin Ferch
mail@robinferch.me

## What the app stores on your device

- The names and addresses of your servers, your display settings and saved searches.
- Your username, password, custom headers, client certificate and notification keys. These are in the iOS Keychain on this device only. They aren't part of iCloud Keychain.
- Pictures from your cameras, briefly, so screens load faster.

You choose what to enter, and nothing works without a server address. Removing a server in the app deletes its sign-in details. iOS can keep Keychain entries after you delete an app, so remove your servers in Foretop first.

## What the app sends to your server

Everything you do in Foretop goes straight to your own Frigate server: sign-in details, settings, searches, photos you add for face recognition and your voice when you talk through a camera. Whoever runs that server decides what happens to this data. If you run it yourself, that's you.

## Other services

- **Talking through a camera.** To find a route to your server, the app asks a public Google server (STUN) for your current internet address. Google sees your IP address. No audio or video goes to Google. This happens only when you use talk or choose WebRTC for live video.
- **Alerts.** If you turn on alerts, Apple delivers them, using an address Apple gives your device. A relay passes them from your server to Apple. The relay sees your device's push address, a random number for your server, the IP address of the sender and the time. Alerts are encrypted on your server and only your device can read them. The relay doesn't store push addresses or alerts. It remembers which alert addresses you turned off, as a code that can't be turned back into the address. You choose the relay. It can be your own or one run by someone else, who is then responsible for it.
- **Links.** Links to Frigate's documentation open in your browser, where that site's own policy applies.

## Permissions

iOS asks before the app uses any of these, and you can change your mind in Settings.

- **Local network**, to reach a server at home.
- **Notifications**, for alerts.
- **Microphone**, only while you talk through a camera.
- **Adding to Photos**, when you save a snapshot or clip. The app can't see your photo library. When you pick a photo, iOS shares only that one.
- **Face ID**, if you turn on App Lock. iOS tells the app only whether it worked.

## This website

The website sets no cookies and has no analytics. It is hosted by GitHub, which records visitors' IP addresses for security. See [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

If you send an email or open an issue on GitHub, your message is used to answer you. Issues on GitHub are public.

## Your rights

You can ask what personal data is held about you, and have it corrected or deleted. You can object to its use, and complain to a data protection authority. Because the app sends nothing to the publisher, there is usually nothing to look up except messages you sent.

The legal bases under the GDPR are providing the app you asked for (Article 6(1)(b)), your consent for permissions (Article 6(1)(a)) and the legitimate interest in answering messages and keeping the website secure (Article 6(1)(f)).

## Recording other people

Cameras can record people who don't know about it. You are responsible for following the law where you live.

## Changes

Changes appear on this page with a new date. Earlier versions are in the [project's history](https://github.com/robinferch/foretop/commits/main/Foretop/Resources/Privacy.md).
