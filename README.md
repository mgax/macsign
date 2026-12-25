# macsign

Using a DigiSign certificate on a SafeNet USB token from a Mac:

- [set up the token](#setup) and log in to ANAF's SPV (Spațiul Privat Virtual);
- [sign PDFs](#signing-pdfs) with the MacSign app in this repo.

Tested with a SafeNet "Token JC" on macOS 27.2.1 (Apple Silicon).

## Setup

1. Download the SafeNet Authentication Client from certSIGN:
   [SAC_10.9.4565.0.dmg](https://www.certsign.ro/files/cd/SAC_10.9.4565.0.dmg).
   This version is for macOS 26 and 27; for older versions see
   [certSIGN's SafeNet page](https://help.certsign.ro/ro/article/safenet-instalarea-dispozitivului-pe-macos-1moj513/).
2. Open the DMG and install the software.
3. Unplug the token, then plug it back in.
4. Go to <https://spv.anaf.ro/> and log in with the "Autentificare cu
   certificat digital" button.

DigiSign's download page only offers Windows drivers. certSIGN's download works
with a DigiSign certificate because the driver is for the SafeNet token, not for
a particular certificate issuer.

## Troubleshooting

### "Eroare autentificare Utilizator neautorizat"

We got this error when the SafeNet driver was not installed: macOS detected the
USB token, but no certificate was available to the browser. Installing the driver
as described above fixed it.

### Other things to try

We did not need these:

- Restart the Mac after installing. certSIGN recommends this, and also
  recommends keeping the token unplugged during installation.
- Check that the certificate shows up in the SafeNet Authentication Client Tools
  app.
- In Firefox, add `/usr/local/lib/libeTPkcs11.dylib` under Security Devices in
  the privacy and security settings.
- If macOS offers to pair the token with your account or keychain, decline;
  certSIGN warns against it.
- Make sure the certificate is
  [registered with ANAF](https://digisign.ro/certificate-registration-procedure-anaf/),
  or, if it was renewed, that the
  [renewal was submitted](https://digisign.ro/instructions-renewal-anaf-electronic-certificate/).

## Signing PDFs

<img src="docs/screenshot.png" width="500" alt="MacSign showing a PDF, with the signature stamp ready to be placed">

MacSign is a small native app that signs a PDF with the certificate on the token
and adds a visible stamp with the signer's name and the time, like DigiSign's
app. It needs the token driver from the setup above and macOS 15 or newer.

1. Drop a PDF on the window, or use Open….
2. Choose the page and drag the stamp into place.
3. Click Sign…, choose where to save, and enter the token PIN when macOS asks.

The original file isn't modified unless you choose to save over it. The signature
is appended to the PDF, so signatures already in it stay valid.

### Installing

1. Download the zip from the
   [latest release](https://github.com/mgax/macsign/releases/latest), unpack it,
   and move MacSign to Applications.
2. Open it. macOS will refuse, because the app isn't notarized by Apple.
3. Go to System Settings → Privacy & Security, scroll down, and click Open Anyway.

Releases are built by [GitHub Actions](.github/workflows/release.yml), which also
publishes a signed statement of which commit each zip was built from. To check a
download, use the [GitHub CLI](https://cli.github.com/) with the command in the
release notes. Check the zip itself; Safari may unpack it and move it to the
Trash.

### Building

To build it yourself, with Xcode installed:

```sh
./scripts/build-app.sh
open build/MacSign.app
```

Run the tests with `swift test`. They use a throwaway key, not the token.

To publish a release, open the
[Release workflow](https://github.com/mgax/macsign/actions/workflows/release.yml),
click Run workflow, and enter a version number.

### Limitations

- The signing time comes from the Mac's clock; there is no trusted timestamp.
- Encrypted PDFs, XFA forms and PDFs certified against changes are refused.
- The app adds a new signature field; it doesn't fill in an existing empty one.
- On rotated pages, Preview and other PDFKit-based apps may not show the stamp.
  It is in the file, and other viewers show it.
