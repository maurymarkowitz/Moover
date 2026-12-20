# Releasing Moover

The `Release` GitHub Actions workflow builds a version tag, signs the app with a
Developer ID certificate, notarizes and staples it, publishes a GitHub Release,
generates a versioned Homebrew cask file, and deploys the Sparkle appcast to
GitHub Pages.

## One-time GitHub setup

1. In **Settings → Pages**, set the publishing source to **GitHub Actions**.
   The workflow deploys the site artifact directly; it does not rely on a push
   to the `main` branch triggering Pages.
2. Create a GitHub Actions environment named `github-pages`. Restrict it to
   `main` and version tags (`v*`). Store the following values there:

   | Name | Type | Value |
   | --- | --- | --- |
   | `APPLE_TEAM_ID` | Variable | Apple Developer Team ID for the Developer ID certificate |
   | `APP_STORE_CONNECT_KEY_ID` | Variable | App Store Connect API key ID |
   | `APP_STORE_CONNECT_ISSUER_ID` | Variable | App Store Connect API issuer ID |
   | `DEVELOPER_ID_P12_BASE64` | Secret | Base64-encoded Developer ID Application certificate exported as `.p12` |
   | `DEVELOPER_ID_P12_PASSWORD` | Secret | Password used when exporting that certificate |
   | `APP_STORE_CONNECT_PRIVATE_KEY` | Secret | Contents of the App Store Connect API `.p8` key |
   | `SPARKLE_EDDSA_PRIVATE_KEY` | Secret | Sparkle EdDSA private key exported from the release Mac’s Keychain |
   | `HOMEBREW_TAP_TOKEN` | Secret | Fine-grained GitHub token with Contents read/write access to `maurymarkowitz/homebrew-tap` |

   Use a protected environment with required approval before production releases
   if you want a human gate before its secrets are available to a run.
3. Export the existing Sparkle private key from the Mac that generated it, then
   store the file directly as a GitHub secret. Do not put the key in the repo or
   paste it into a chat:

   ```sh
   SPARKLE_BIN="DerivedData/Moover/SourcePackages/artifacts/sparkle/Sparkle/bin"
   "$SPARKLE_BIN/generate_keys" -x "$HOME/sparkle-private-key"
   gh secret set SPARKLE_EDDSA_PRIVATE_KEY --env github-pages < "$HOME/sparkle-private-key"
   rm "$HOME/sparkle-private-key"
   ```

4. Make sure GitHub Actions is allowed to create releases. The workflow needs
   `contents: write`, `pages: write`, and `id-token: write` permissions.

## Making a release

Create and push a version tag from the release commit:

```sh
git tag v1.2.3
git push origin v1.2.3
```

The workflow also supports a manual run with an existing version tag. It refuses
to replace an already-published release asset, since Sparkle update URLs must
remain immutable.

The tag without its leading `v` sets both the marketing version and
`CFBundleVersion`. Use a new, higher version for every release because Sparkle
compares `CFBundleVersion` to decide whether an update is newer.

## Homebrew cask

Each release includes a generated `moover.rb` cask file with that release’s
version, archive URL, and SHA-256. The file is attached to the GitHub Release
and published as `Casks/moover.rb` in `maurymarkowitz/homebrew-tap`. Users can
install it with `brew install --cask maurymarkowitz/tap/moover`.
