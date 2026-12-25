# macsign

How to log in to ANAF's SPV (Spațiul Privat Virtual) from a Mac, using a
DigiSign certificate on a SafeNet USB token.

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
