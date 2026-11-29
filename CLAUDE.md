# Working on this repo

- When a task is done, merge it into `main` and push. Committing straight to `main` is fine;
  if a session has to use a feature branch, fast-forward or merge it into `main` at the end.
- No Swift toolchain in cloud sessions: run the `Build` workflow (`build.yml`, workflow_dispatch)
  to check that the app compiles before merging.
- UI strings are localized to German through `Tools/make_xcstrings.py`; add new strings there and
  regenerate `AnimalGuide/Localizable.xcstrings`.
