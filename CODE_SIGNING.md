# Code signing policy

Smart REBIT is applying for free code signing from [SignPath.io](https://about.signpath.io/) with a certificate held by [SignPath Foundation](https://signpath.org/). Activation is pending. See the [applicable terms](https://signpath.org/terms) and the [privacy policy](PRIVACY.md).

## Responsibilities

- Author and reviewer — [@rikishi1996](https://github.com/rikishi1996) maintains the fork, reviews external contributions and reviews changes to the build and dependencies.
- Approver — [@rikishi1996](https://github.com/rikishi1996) reviews candidate provenance and approves each release signing request in SignPath.

Maintainers must use multi-factor authentication on GitHub and SignPath. Reviewers check the source commit, the pinned upstream and dependency versions, the build log and the version before approval.

## Build and verification

The [Windows workflow](.github/workflows/sign-cliente.yml) builds `SmartREBIT-Cliente-Setup.exe` from the exact selected fork commit on a GitHub-hosted runner and generates the corresponding source archive. The [artifact configuration](smartrebit/deploy/signpath-cliente.xml) restricts signing to that installer and verifies the product name and version. Bundled upstream components retain their own signatures where present.

The maintainer can run a build by leaving `sign` disabled. After admission, select the reviewed default branch and enable `sign` to submit the built artifact from that run. The workflow waits for manual approval, verifies the Authenticode signature and timestamp, then produces the installer and its SHA-256. Publication requires a separate release decision and signed update manifest based on the finalized package hash.

## Configuration after admission

Use the [SignPath integration for GitHub](https://docs.signpath.io/trusted-build-systems/github) with this repository and the release signing policy. Import the artifact configuration and set the Actions variables `SIGNPATH_ORGANIZATION_ID`, `SIGNPATH_PROJECT_SLUG`, `SIGNPATH_POLICY_SLUG` and `SIGNPATH_ARTIFACT_SLUG`. Store the token for the signing submitter as the `SIGNPATH_API_TOKEN` secret in the `signpath-cliente` Actions environment, which permits the release branch only. SignPath manages the private Authenticode key.

The build reads the deployment’s public keys from Actions variables `SMARTREBIT_SERVER_PUBLIC_KEY` and `SMARTREBIT_UPDATE_PUBLIC_KEY`. The update manifest’s private key, the Android signing key and the release server credentials stay outside GitHub. See the [build and release guide](smartrebit/README.md).
