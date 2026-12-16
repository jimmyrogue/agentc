# AGENTS.md

## Release Policy

- **Prefer rolling builds (`main-latest`) over new version tags.**
  - Everyday releases use SemVer build metadata format: `<baseVersion>+<commitCount>.<shortSHA>` (for example, `1.8.1+321.0bf7651`).
  - Push changes directly to `origin main`. `.github/workflows/release-macos-app.yml` automatically builds the Linux ARM64 bootstrap and macOS app/DMG, updates the `main-latest` tag, and publishes `update.json`.
  - **Do not** create or push a new `vX.Y.Z` tag for routine fixes or features unless the user explicitly asks for a milestone release tag.

## Git Remotes

- Push branches and releases to `origin` (`jimmyrogue/agentc`), not `upstream` (`laosb/agentc`).

## Local Build & Install

- Build and install the macOS app locally with `./build-app.sh --install`.
- If `Sources/agentc-bootstrap/` changed, rebuild the static Linux ARM64 bootstrap first using the `swift-6.4.2-RELEASE` toolchain and `--swift-sdk aarch64-swift-linux-musl`, then copy it to `~/.agentc/bin/bootstrap` before running `./build-app.sh --install`.
