# Working on this repo

- When a task is done, merge it into `main` and push. Committing straight to `main` is fine;
  if a session has to use a feature branch, fast-forward or merge it into `main` at the end.
- Merge and push to `main` right away; don't hold work on a branch waiting for CI (TestFlight
  builds from `main`). No Swift toolchain in cloud sessions: pushes to `main` run the `Build`
  workflow (`build.yml`); check its result afterwards and fix any failure directly on `main`.
- UI strings are localized to German through `Tools/make_xcstrings.py`; add new strings there and
  regenerate the `Localizable.xcstrings` of the app, the widget and the share extension
  (`python3 Tools/make_xcstrings.py AnimalGuide/Localizable.xcstrings AnimalGuideWidget/Localizable.xcstrings AnimalGuideShare/Localizable.xcstrings`).
