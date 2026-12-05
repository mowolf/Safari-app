# Animal Guide link pages

The public fallback for Animal Guide’s animal URLs. Example:
[Gray Heron](https://animalguide.moritzwolf.com/animal/?id=4954&name=Grey%20Heron).
The species name is a display hint. The taxon ID determines which animal the app opens.

In this repository's **Settings → Pages**, select **GitHub Actions** as the source.
The workflow publishes only `web/site`. Set the Pages custom domain to
`animalguide.moritzwolf.com`. In the domain's DNS, set the `animalguide` CNAME to
`mowolf.github.io` and enable **Enforce HTTPS** in the Pages settings after GitHub
provisions the certificate.

The workflow reuses the existing `APPLE_TEAM_ID` secret, or a repository Actions
variable of the same name if set. Set `INSTALL_URL` to the App Store product URL or
public TestFlight invitation, then run **Deploy Animal Guide website**.

The workflow generates `/.well-known/apple-app-site-association` and installation
information at deploy time. A valid association and an iOS build signed with the
Associated Domains entitlement are required for iOS to open shared HTTPS links.
The fallback’s Open button uses `animalguide://animal/<id>` for installed builds.
There are no user sightings or private app assets in this repository.

For a local preview, run `python3 build_site.py` from `web/` and then
`python3 -m http.server 3000 --directory site`.
