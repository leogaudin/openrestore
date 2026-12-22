# App Review notes

What to paste into App Store Connect is what lies between the two rules.

---

OpenRestore restores and enlarges old photos. It has no accounts and nothing to sign in to. It needs an Apple silicon Mac and macOS 15 or later.

HOW TO TRY IT
1. Click Choose Photos, or drop a photo on the window. A small one, under 500 pixels, is quickest.
2. For the quickest try, open the Model menu on the right and download "Real-ESRGAN" (34 MB), which takes seconds. The recommended model, "Kandinsky", is a 2.4 GB download and takes a minute or more a photo.
3. Click Restore, then drag the slider to compare, and click Export to save the result.

IN-APP PURCHASE
"OpenRestore Pro" is a single non-consumable purchase (org.leogaudin.openrestore.pro). Free users restore one photo at a time, up to 1600 pixels on the long side, with every model and no watermark. Pro adds sizes up to 7680 pixels and restoring a whole folder. To reach the purchase screen, click Restore a Folder, or open Settings (Command-comma) and click Unlock Pro. "Restore Purchase" is on the same screen.

DOWNLOADS
The models are data files from Hugging Face, checked against a known checksum. They contain no executable code.

THIRD-PARTY AI AND FACE DATA
No AI service is used: the models run on the Mac, and photos never leave it. The app asks Apple's Vision framework where faces are, only to suggest an area to try first. That position is kept in memory while the photo is open; nobody is identified, and no face data is stored or sent.

SANDBOX AND PRIVACY
The app reads and writes only the files and folders the person picks, and connects out only to download a model or for the App Store purchase. No account, no analytics, no tracking. The privacy policy is at https://github.com/leogaudin/openrestore/blob/main/PRIVACY.md.

Source code: https://github.com/leogaudin/openrestore

---
