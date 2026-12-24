# Security policy

## Report a problem privately

Please do not open a public issue for a security problem.

Use GitHub private vulnerability reporting: open the Security tab of the repository, choose Report a vulnerability, and fill in the form. Only the maintainers can read it.

Please include the version, what you did, what you expected and what happened. Do not include device serial numbers, Bluetooth addresses or other personal data.

## What to expect

The maintainers aim to reply within seven days. This is a small volunteer project, so there is no fixed fix time. A confirmed problem is fixed in a pull request and noted in the release notes once users can update.

## Scope

The app reads the Vocaster's state and never changes a setting. It has no network code and sends no data. Problems in the device reader, the bundled libusb build, the packaging scripts and the continuous integration workflows are in scope.

## Supported versions

Only the latest version is supported. The macOS package is ad-hoc signed and not notarised; see the README, section Install and first open.
