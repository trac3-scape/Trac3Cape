# Trac3Cape download site

The static site lives in `site/index.html` and is populated by `tools/site.cjs`.

The site exposes the unsigned arm64 IPA, source archive, recipe archive, SHA-256, signing notice, compatibility notes, and build number. It does not claim that a successful write enables unsupported hardware features.

Build the site metadata with:

```text
node tools/site.cjs
node tests/verify-site.cjs
```

The GitHub Actions workflow publishes the same artifacts as workflow artifacts and release assets. Use the supported Intel runner label `macos-15-large`; the host architecture does not affect the arm64 iOS target. `macos-14-arm64-us-xl` is not a valid GitHub-hosted runner label.
