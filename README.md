# MacSign

Log in to ANAF and sign PDFs on a Mac, using a DigiSign certificate on a SafeNet
USB token.

## Set up the token

1. Install the SafeNet driver, following
   [certSIGN's instructions](https://help.certsign.ro/ro/article/safenet-instalarea-dispozitivului-pe-macos-1moj513/#2-cum-se-instaleaza-dispozitivul-safenet-pe-macos).
   It works with DigiSign certificates too.
2. Unplug the token and plug it back in.

## Log in to ANAF

Go to <https://spv.anaf.ro/> and click "Autentificare cu certificat digital".

## Sign PDFs

<img src="docs/screenshot.png" width="500" alt="MacSign showing a PDF, with the signature stamp ready to be placed">

1. Download MacSign from the
   [latest release](https://github.com/mgax/macsign/releases/latest), unzip it,
   and move it to Applications. It needs macOS 15 or newer.
2. Open it. macOS will block it the first time; go to System Settings → Privacy &
   Security and click Open Anyway.
3. Drop a PDF on the window and drag the stamp into place.
4. Click Sign…, choose where to save, and enter the token PIN.
