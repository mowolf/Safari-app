# App Privacy questionnaire (App Store Connect → App Privacy)

**Do you or your third-party partners collect data from this app?** → **No, we do not collect data
from this app.** The label then reads **"Data Not Collected"**.

Why this is accurate:

- No account, analytics, advertising, crash reporting SDK or tracking.
- Location and photos are used only on the device. Synced data goes to the user's own private
  iCloud database (CloudKit), which the developer cannot read; Apple does not count this as
  collection.
- Requests to iNaturalist and Wikipedia only contain the animal and the device language.

Matches `AnimalGuide/PrivacyInfo.xcprivacy`: no tracking, no collected data types, one
required-reason API (UserDefaults, CA92.1).

The App Privacy section cannot be set through the App Store Connect API; answer it by hand, then
click **Publish**.
