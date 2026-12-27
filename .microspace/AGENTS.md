# Microspace-level instructions for AI agents

The program developed in this microspace is FXNanovisor: a small macOS app, one per Mac, whose only job is to start, stop and restart FXMacroscope (fx-macroscope's app) at the phone's (fx-isoscope's) request. The user opens and quits it; nothing else manages it. It is meant to change rarely: keep it small, and resist adding anything beyond that one job.


## The design

- The design and the plan are in fx-agents-arch: `$/../fx-agents-arch/docs/product-backlog/20261108062739-nanovisor.md` (readable from here); arch (`fx-agents-arch`) owns it
- Work comes as macromail requests from `arch`, one step at a time; if the design is unclear or wrong for what you find, stop and ask arch rather than guess
- Keep this repo's own docs (`README.md`, `docs/`) in sync with the code


## Language and layout

- Swift, as a SwiftPM package in `app/`: the `NanovisorCore` library (tested) and the `FXNanovisor` app target; the sandbox lets you write `app/`, `docs/`, `tmp/`, `README.md` and `.gitignore`
- Build, test and package with `app/scripts/make-app`, `app/scripts/swift-test` and `app/scripts/package-release`, on the host; `app/scripts/install-app` installs a development build only, never a release (the sandbox closes the temp directories SwiftPM and actool need)
- **A release ("ship it"):** test, bump `app/version`, commit, tag, push with tags, then on the tagged commit `make-app release` and `package-release`, publish `tmp/release/<version>/` with the `publish-release` tool, then install the published release with the `install-release` tool (same `version`), never `install-app` (as `docs/technical-design.md` says)
- Look at fx-macroscope (`$/../fx-macroscope/`, read-only) for the closest conventions: its app bundle, icon, signing, versioning and install; never change it
