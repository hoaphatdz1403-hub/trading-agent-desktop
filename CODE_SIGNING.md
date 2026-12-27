# Code signing policy

**Status** · No publisher signature is claimed for [v0.4.5](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/releases/tag/v0.4.5). Neither SignPath nor Eclipse nor Microsoft Store has signed that release. A checksum alone does not authenticate its publisher. [Verification instructions](docs/SIGNING.md).

## Windows

We are seeking free signing for Windows builds. The following credit applies **only to a future release explicitly marked as signed through the program**, subject to acceptance and verification of each file.

> Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

- Authors and committers, reviewers of external changes, and release approver — [@hoaphatdz1403-hub](https://github.com/hoaphatdz1403-hub), the current sole maintainer. External contributors cannot approve releases. Review includes code, build definitions, dependencies and packaging.
- Before signing, all team members must use multi-factor authentication for source control and SignPath. The approver checks the exact source revision, build origin, test results, requested paths and version. Every signing request requires explicit human approval. No automatic approval or signing of pull requests.
- Only our own application, uninstaller and installer built from this public repository on GitHub-hosted runners are candidates. The policy excludes prebuilt downloads, user uploads and third-party libraries. All submitted files must use the same project product name and version per build.
- Store packages follow Microsoft's independent submission and certification process. Builds for internal checks are not evidence of Store approval.

## macOS

A release will say that it is notarized only after checking the Developer ID signature, a stapled ticket and Gatekeeper's assessment. A local ad hoc signature is insufficient. No foundation affiliation is implied.

## Privacy and incident reporting

See the [privacy policy](PRIVACY.md), [third-party notices](THIRD_PARTY_NOTICES.md) and [installation and removal instructions](INSTALL.md). Report a suspected release mismatch through [project support](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/issues). Include the public release URL and SHA-256 only. Do not post keys, personal information, reports or exploit details. We will review reports and coordinate with the relevant signing service where necessary.
