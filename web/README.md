# Animal Guide link pages

The public fallback for Animal Guide’s animal URLs. Example:
[Gray Heron](https://mowolf.github.io/Safari-app/animal/?id=4954&name=Grey%20Heron).
The species name is a display hint. The taxon ID determines which animal the app opens.

In this repository's **Settings → Pages**, select **GitHub Actions** as the source.
The workflow publishes only `web/site`, at `https://mowolf.github.io/Safari-app/`.

The workflow reuses the existing `APPLE_TEAM_ID` secret, or a repository Actions
variable of the same name if set. Set `INSTALL_URL` to the App Store product URL or
public TestFlight invitation, then run **Deploy Animal Guide website**.

The workflow generates `/.well-known/apple-app-site-association` and installation
information at deploy time. Apple only reads the association from the domain root, so for
links to open the app directly, copy the deployed
`https://mowolf.github.io/Safari-app/.well-known/apple-app-site-association` into a
`mowolf/mowolf.github.io` Pages repository at the same path, with a `.nojekyll` file
at the repository root so that Pages publishes the `.well-known` folder. A valid association and an iOS build signed with the
Associated Domains entitlement are required for iOS to open shared HTTPS links.
The fallback’s Open button uses `animalguide://animal/<id>` for installed builds.
There are no user sightings or private app assets in this repository.

For a local preview, run `python3 build_site.py` from `web/` and then
`python3 -m http.server 3000 --directory site`.
