# TIDAL Connect for Lyrion Music Server (experimental)

Play from the TIDAL app on your LMS players over the local network.

## Install

You need the regular **TIDAL** plugin signed in and able to play a track, plus an authorized TIDAL Connect device PEM.

1. In LMS, open **Settings → Manage Plugins**.
2. Under **Additional Repositories**, add the following URL and click **Apply**:

   ```
   https://raw.githubusercontent.com/kaste/lms-plugin-tidal-connect/main/repo/repo.xml
   ```

3. Select **TIDAL Connect** in the third-party plugins list, click **Apply**, and let LMS restart. LMS offers subsequent updates from the same repository.
4. Open **Manage Plugins → TIDAL Connect → Settings**, paste the PEM (certificate chain and matching unencrypted private key), and click **Apply**. Connected players are enabled by default; uncheck any you don't want advertised.
5. On the same LAN, open the TIDAL app's output picker and select your player.

The repository install requires a published release. Before the first release, use the [development install](#installing-a-development-copy) instead.

## How it works

Everything runs inside LMS in Perl. No companion service, Python, Avahi, client ID, or address configuration. The plugin binds receivers on LMS's advertised IPv4 LAN interface. Discovery uses UDP 5353; each player has a separate TLS port. Use only on a trusted LAN: the certificate identifies the receiver to the app, not the phone's user to LMS.

The certificate is not supplied. A TIDAL login or self-signed certificate is not a substitute. Import over a trusted connection; the settings page disables the PEM field when LMS HTTP debug logging is enabled. The PEM is saved separately from plugin preferences in the LMS prefs directory (owner-only on Unix). Blank means keep; Remove and Apply deletes it. A bad replacement leaves the previous certificate intact.

## Installing a development copy

Copy the root `*.pm` files, `install.xml`, `strings.txt`, and `HTML/` to `TIDALConnect/` under an LMS plugin directory (see **Settings → Information**). Restart LMS, then follow steps 4–5 above. Use one installation method at a time; don't leave a manual copy alongside the repository-managed plugin.

## Playback scope

Casting replaces the player's playlist. LMS streams the tracks with the account and quality configured for the player, not the account credential from the phone. The receiver supports local and cloud queue windows, play/pause, stop, seek, volume/mute, skipping and selection within the window, and reports LMS playback changes to the controller.

One connected controller per player. Queues currently cover one window (up to 20 items either side); window extension, later cloud queue edits, dynamic shuffle/repeat, video, and cloud token renewal are not implemented. This is an independent implementation, not a certified integration. Interoperability with the production TIDAL app still needs testing with an authorized device certificate.

Wire reference: [tidal-connect-ng](https://github.com/resurekto/tidal-connect-ng/tree/5362681) (0BSD).

## Releasing

Set the version in `install.xml`, commit, and push a tag with that exact version (for example, `0.1.0`). Alternatively, run **Actions → Publish → Run workflow** on the release commit's branch. The workflow publishes `TIDALConnect.zip` as a GitHub release asset, then updates `repo/repo.xml` on the default branch with the download URL and the ZIP's SHA-1, which LMS checks before installing.

To inspect the package locally without publishing: `sh repo/package.sh /tmp/TIDALConnect.zip` (packages the committed files from `HEAD`).
