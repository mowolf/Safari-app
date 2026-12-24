# App Store submission kit – Wildtome

Everything App Store Connect asks for. Builds upload automatically: every push to `main` → TestFlight
(see the main README). App Store Connect app ID `6840270057`, bundle ID `com.mowolf.AnimalGuide`.

| File | Where it goes |
| --- | --- |
| [`metadata/en-US.md`](metadata/en-US.md), [`metadata/de-DE.md`](metadata/de-DE.md) | All listing texts: Name and Subtitle (App Information, max 30 each), Promotional Text (max 170, editable any time), Keywords (max 100, comma-separated), Description (max 4000) |
| `privacy-policy.md` | Hosted at <https://mowolf.github.io/Safari-app/privacy/> (`web/site/privacy/`) |
| `app-privacy.md` | App Privacy questionnaire → "Data Not Collected" |
| `review-notes.md` | Version → App Review Information → Notes |
| `push.py` | Uploads all of the above and the settings below through the App Store Connect API |
| `listing.py` | Reads the texts out of `metadata/*.md` for `push.py` and `check.sh` |
| `asc.py` | API client; key from the keychain item "AppStore Connect key" |
| `check.sh` | Checks text lengths and screenshot sizes |

The website pages (`web/site/privacy/`, `web/site/support/`) are deployed by the *Deploy Wildtome
website* workflow. Regenerate `web/site/privacy/index.html` when `privacy-policy.md` changes.

## Settings

| Field | Value |
| --- | --- |
| Primary language | English (U.S.); German listing in `metadata/de-DE.md` |
| Category | Primary **Reference**, secondary **Travel** |
| Content rights | **Yes**, contains third-party content and has the rights: iNaturalist, Xeno-canto and Animal Sound Archive photos and sounds (CC licences, credited), Wikipedia texts (CC BY-SA), iNaturalist range maps (CC BY 4.0) |
| Age rating | Every question **None / No** → 4+. No web view (links open Safari), no user-generated content shared with others, no messaging, no ads |
| Price | **Free** – required, since some photos are CC BY-NC |
| Availability | All territories, new territories automatically |
| Mac / Vision Pro | Keep **Make this app available** on Mac (Apple silicon) on; runs as the iPad app |
| Encryption | Answered in the build (`ITSAppUsesNonExemptEncryption = NO`) |
| Copyright | `2026 Moritz Wolf` |
| Support URL | <https://mowolf.github.io/Safari-app/support/> |
| Marketing URL | <https://mowolf.github.io/Safari-app/> |
| Privacy Policy URL | <https://mowolf.github.io/Safari-app/privacy/> |
| App Review contact | Moritz Wolf, apps@moritzwolf.com, phone (not stored here); no sign-in needed |

## Upload

```sh
python3 -m venv /tmp/asc && /tmp/asc/bin/pip install pyjwt cryptography
REVIEW_PHONE='+49 …' /tmp/asc/bin/python appstore/push.py              # texts and settings
/tmp/asc/bin/python appstore/push.py --build 118                        # also selects build 118
```

`push.py` can run again after any text change.

## Checklist

0. - [ ] **Save the new name** in App Store Connect (`push.py` does it); an error means it is taken.
1. - [ ] **Widget and iCloud build.** `APP_CAPABILITIES` is `enabled` since 13 Dec 2026; builds up to 117
     were made before and have no widget or sync. Submit a build made after that (check the
     TestFlight workflow summary for "Built without widget" – it must not be there).
2. - [ ] **CloudKit schema deployed to production** with all record types (`CloudKit/schema.ckdb`, see `TODO.md`), otherwise sync fails in the App Store build.
3. - [ ] Website pages live: privacy and support URLs above return the pages.
4. - [ ] `push.py` run: texts (EN + DE), categories, content rights, age rating, copyright, URLs,
     review details, free price, availability.
5. - [ ] **App Privacy** (by hand, no API): "Data Not Collected", then *Publish* (`app-privacy.md`).
6. - [ ] **Retake the screenshots**, the current ones are from before plants and the new layout: iPhone 6.9" (1320 × 2868) and iPad 13" (2064 × 2752), EN + DE:
     `screenshots/take.sh` (simulator), then `python3 screenshots/upload.py` (replaces the uploaded ones).
7. - [ ] **Build** selected on the version page (`push.py --build N`).
8. - [ ] **EU trader status** (Business → Digital Services Act). A free app without payments can declare
     *not a trader*; otherwise address, phone and e-mail are shown on the product page.
9. - [ ] Version release: manual or automatic after approval (currently automatic).
10. - [ ] *Add for Review* → *Submit*.
