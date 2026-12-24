# App Privacy questionnaire (App Store Connect → App Privacy)

**Do you or your third-party partners collect data from this app?** → **No, we do not collect data
from this app.** The label then reads **"Data Not Collected"**.

Why this is accurate:

- No account, analytics, advertising, crash reporting SDK or tracking.
- Location and photos are used only on the device. Synced data goes to the user's own private
  iCloud database (CloudKit), which the developer cannot read; Apple does not count this as
  collection.
- Requests to iNaturalist, Wikipedia, Xeno-canto and the Animal Sound Archive only contain the
  species and the device language, with one exception:
- **Identify Photo** (online, photo with a place) sends the photo's coordinates and months to
  iNaturalist to count observations nearby (`NearbyObservations`), without any identifier. Apple's
  definition of "collect" leaves out data only used to answer a request in real time. Check that you
  agree this applies to iNaturalist; if not, declare *Precise Location → App Functionality, not
  linked to the user, not used for tracking*.

Matches `AnimalGuide/PrivacyInfo.xcprivacy`: no tracking, no collected data types, one
required-reason API (UserDefaults, CA92.1).

The App Privacy section cannot be set through the App Store Connect API; answer it by hand, then
click **Publish**.
