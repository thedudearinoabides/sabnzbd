# Security policy

## Reporting a vulnerability

Please report security problems in this repository's build pipeline,
scripts or image configuration privately through GitHub's
[private vulnerability reporting](https://github.com/thedudearinoabides/sabnzbd/security/advisories/new).
Do not open a public issue.

Vulnerabilities in SABnzbd itself must be reported to the SABnzbd project
(see [their security policy](https://github.com/sabnzbd/sabnzbd/security));
this project repackages SABnzbd and cannot fix its code.

## What is scanned

- **Image:** every build and a daily rescan, with Trivy. Fixable MEDIUM or
  higher findings outside SABnzbd's own source tree block a release. That
  includes Alpine packages and every Python dependency in the image's venv,
  because this repository chooses and can upgrade them
  ([requirements-overrides.txt](requirements-overrides.txt)). All findings
  are published (run summary, Security tab, signed `vuln` attestation on
  every image).
- **Code:** every push and pull request: ShellCheck (shell scripts),
  Hadolint (Dockerfile), zizmor and CodeQL (GitHub Actions workflows), and
  Trivy (secrets, misconfiguration). Results are in the Security tab.
- **Practices:** OpenSSF Scorecard, published at scorecard.dev.

## Release integrity

Images are only built and pushed from `main`, by this repository's workflow,
in a protected environment. Every image is signed with Sigstore (keyless) and
carries an SBOM and a vulnerability attestation; see the README for
`cosign verify` commands.
