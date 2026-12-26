# Datenschutzerklärung

Für die App Foretop für iPhone und iPad und für diese Website. Zuletzt geändert am 26. Dezember 2026.

**Kurz gesagt:** Foretop verbindet sich mit den Frigate-Servern, die du hinzufügst. Es gibt kein Konto, keine Werbung und keine Analyse. Der Herausgeber erhält weder deine Videos noch deine Anmeldedaten noch Informationen darüber, wie du die App nutzt.

## Verantwortlich

Robin Ferch
mail@robinferch.me

## Was die App auf deinem Gerät speichert

- Namen und Adressen deiner Server, deine Anzeigeeinstellungen und gesicherte Suchen.
- Benutzername, Passwort, eigene Header, Client-Zertifikat und Schlüssel für Mitteilungen. Sie liegen im iOS-Schlüsselbund, nur auf diesem Gerät. Sie gehören nicht zum iCloud-Schlüsselbund.
- Bilder deiner Kameras, für kurze Zeit, damit Ansichten schneller laden.

Du entscheidest, was du einträgst. Ohne Serveradresse funktioniert allerdings nichts. Wenn du einen Server in der App entfernst, werden seine Anmeldedaten gelöscht. iOS kann Einträge im Schlüsselbund behalten, nachdem du eine App gelöscht hast. Entferne deine Server deshalb vorher in Foretop.

## Was die App an deinen Server sendet

Alles, was du in Foretop tust, geht direkt an deinen eigenen Frigate-Server: Anmeldedaten, Einstellungen, Suchen, Fotos, die du für die Gesichtserkennung hinzufügst, und deine Stimme, wenn du über eine Kamera sprichst. Was mit diesen Daten geschieht, entscheidet, wer den Server betreibt. Betreibst du ihn selbst, bist du das.

## Andere Dienste

- **Über eine Kamera sprechen.** Um einen Weg zu deinem Server zu finden, fragt die App einen öffentlichen Server von Google (STUN) nach deiner aktuellen Internetadresse. Google sieht dabei deine IP-Adresse. Ton und Video gehen nicht an Google. Das geschieht nur, wenn du sprichst oder WebRTC für Live-Video wählst.
- **Mitteilungen.** Wenn du Mitteilungen einschaltest, stellt Apple sie zu und nutzt dafür eine Adresse, die Apple deinem Gerät gibt. Ein Relay reicht sie von deinem Server an Apple weiter. Das Relay sieht die Push-Adresse deines Geräts, eine Zufallszahl für deinen Server, die IP-Adresse des Absenders und die Uhrzeit. Dein Server verschlüsselt die Mitteilungen, und nur dein Gerät kann sie lesen. Das Relay speichert weder Push-Adressen noch Mitteilungen. Es merkt sich, welche Mitteilungsadressen du abgeschaltet hast, und zwar als Code, aus dem sich die Adresse nicht zurückrechnen lässt. Du wählst das Relay. Es kann dein eigenes sein oder das einer anderen Person, die dann dafür verantwortlich ist.
- **Links.** Links zur Dokumentation von Frigate öffnen sich in deinem Browser. Dort gilt die Datenschutzerklärung der jeweiligen Seite.

## Berechtigungen

iOS fragt dich, bevor die App etwas davon nutzt. In den Einstellungen kannst du es dir jederzeit anders überlegen.

- **Lokales Netzwerk**, um einen Server zu Hause zu erreichen.
- **Mitteilungen**, für Alarme.
- **Mikrofon**, nur während du über eine Kamera sprichst.
- **Zu Fotos hinzufügen**, wenn du einen Schnappschuss oder Clip sicherst. Die App kann deine Fotomediathek nicht sehen. Wählst du ein Foto aus, gibt iOS nur dieses eine frei.
- **Face ID**, wenn du die App-Sperre einschaltest. iOS teilt der App nur mit, ob es geklappt hat.

## Diese Website

Die Website setzt keine Cookies und nutzt keine Analyse. Sie liegt bei GitHub. GitHub speichert zur Sicherheit die IP-Adressen der Besucher. Mehr dazu steht in der [Datenschutzerklärung von GitHub](https://docs.github.com/de/site-policy/privacy-policies/github-general-privacy-statement).

Wenn du eine E-Mail schreibst oder auf GitHub ein Issue eröffnest, wird deine Nachricht genutzt, um dir zu antworten. Issues auf GitHub sind öffentlich.

## Deine Rechte

Du kannst Auskunft darüber verlangen, welche personenbezogenen Daten über dich gespeichert sind, und sie berichtigen oder löschen lassen. Du kannst ihrer Nutzung widersprechen und dich bei einer Datenschutzbehörde beschweren. Weil die App nichts an den Herausgeber sendet, gibt es meist nichts außer den Nachrichten, die du selbst geschickt hast.

Rechtsgrundlagen nach der DSGVO sind die Bereitstellung der App, um die du gebeten hast (Artikel 6 Absatz 1 Buchstabe b), deine Einwilligung bei Berechtigungen (Artikel 6 Absatz 1 Buchstabe a) und das berechtigte Interesse, Nachrichten zu beantworten und die Website sicher zu betreiben (Artikel 6 Absatz 1 Buchstabe f).

## Aufnahmen anderer Personen

Kameras können Menschen aufnehmen, die nichts davon wissen. Du bist dafür verantwortlich, das Recht an deinem Wohnort einzuhalten.

## Änderungen

Änderungen erscheinen auf dieser Seite mit neuem Datum. Frühere Fassungen stehen im [Verlauf des Projekts](https://github.com/robinferch/foretop/commits/main/Foretop/Resources/Privacy.de.md).
